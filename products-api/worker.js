// Serveur Yuko: un code-barres absent des bases -> recherche web, lecture des pages, controle,
// et la reponse est gardee pour tout le monde. Voir README.md.
import { DurableObject } from "cloudflare:workers";
import { AGENT, allowed, find, normalize, shelf } from "./lookup.js";
import { byCode, byName, identify, join } from "./catalog.js";

const DAY = 86_400_000;
/** Combien de temps une reponse reste valable, selon ce qu'elle contient. */
const KEEP = { found: 180 * DAY, partial: 30 * DAY, nothing: 14 * DAY };
const SHARDS = 16;

const json = (body, status = 200, seconds = 0) =>
  Response.json(body, { status, headers: { "Cache-Control": seconds ? `public, max-age=${seconds}` : "no-store", "X-Content-Type-Options": "nosniff" } });

/** Lit au plus `max` octets: une page sans fin ne doit pas remplir la memoire. */
async function text(response, max) {
  const reader = response.body?.getReader();
  if (!reader) return "";
  const parts = []; let size = 0;
  while (size < max) {
    const { done, value } = await reader.read();
    if (done) break;
    parts.push(value); size += value.byteLength;
  }
  await reader.cancel().catch(() => {});
  const all = new Uint8Array(size); let at = 0;
  for (const p of parts) { all.set(p, at); at += p.byteLength; }
  const charset = /charset=["']?([\w-]+)/i.exec(response.headers.get("content-type") ?? "")?.[1] ?? /<meta[^>]+charset=["']?([\w-]+)/i.exec(new TextDecoder("latin1").decode(all.subarray(0, 2048)))?.[1];
  try { return new TextDecoder(charset ?? "utf-8").decode(all); } catch { return new TextDecoder().decode(all); }
}

/** Compteurs du jour, un seul pour tout le serveur: sans lui, aucune recherche payante ne part. */
export class Budget extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    ctx.storage.sql.exec("CREATE TABLE IF NOT EXISTS used(day TEXT, who TEXT, n INTEGER, PRIMARY KEY(day, who))");
  }
  /** Vrai si `who` peut encore depenser `cost`, et le compte. */
  take(who, cost, limit) {
    const sql = this.ctx.storage.sql, day = new Date().toISOString().slice(0, 10);
    sql.exec("DELETE FROM used WHERE day <> ?", day);          // rien n'est garde d'un jour a l'autre
    const n = sql.exec("SELECT n FROM used WHERE day = ? AND who = ?", day, who).toArray()[0]?.n ?? 0;
    if (n + cost > limit) return false;
    sql.exec("INSERT INTO used VALUES(?, ?, ?) ON CONFLICT(day, who) DO UPDATE SET n = n + ?", day, who, cost, cost);
    return true;
  }
  used(who) {
    const sql = this.ctx.storage.sql, day = new Date().toISOString().slice(0, 10);
    sql.exec("DELETE FROM used WHERE day <> ?", day);
    return sql.exec("SELECT n FROM used WHERE day = ? AND who = ?", day, who).toArray()[0]?.n ?? 0;
  }
}

/** La memoire et la recherche. Meme code = meme objet: deux scans simultanes, une seule recherche. */
export class Products extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    this.running = new Map();
    ctx.storage.sql.exec(`CREATE TABLE IF NOT EXISTS product(code TEXT PRIMARY KEY, body TEXT, status TEXT, at INTEGER);
                          CREATE TABLE IF NOT EXISTS robots(host TEXT PRIMARY KEY, body TEXT, at INTEGER);`);
  }

  saved(code) {
    const r = this.ctx.storage.sql.exec("SELECT body, status, at FROM product WHERE code = ?", code).toArray()[0];
    return r && Date.now() - r.at < KEEP[r.status] ? JSON.parse(r.body) : null;
  }

  /** `base`: ce que le catalogue sait deja (nom, marque, type). */
  async lookup(code, base = null) {
    const old = this.saved(code);
    if (old) return old;
    if (!this.running.has(code)) this.running.set(code, this.search(code, base).finally(() => this.running.delete(code)));
    return this.running.get(code);
  }

  async search(code, base) {
    const started = Date.now(), env = this.env, budget = env.BUDGET.getByName("budget");
    let searches = 0, blocked = false;
    const found = await find(code, {
      search: async (q, gl, hl) => {
        if (!(await budget.take("search", 1, Number(env.DAILY_SEARCHES)))) { blocked = true; return null; }
        searches++;
        const r = await fetch("https://google.serper.dev/search", { method: "POST", headers: { "X-API-KEY": env.SERPER_API_KEY, "Content-Type": "application/json" }, body: JSON.stringify({ q, gl, hl, num: 10 }), signal: AbortSignal.timeout(10_000) }).catch(() => null);
        if (!r?.ok) { console.error(JSON.stringify({ event: "search_failed", status: r?.status ?? 0 })); blocked = true; return null; }
        return ((await r.json()).organic ?? []).map((x) => ({ title: x.title ?? "", link: x.link ?? "", snippet: x.snippet ?? "" }));
      },
      page: (u) => this.page(u),
      ai: async (system, user, schema) => {
        try {
          const r = await env.AI.run(env.MODEL, { messages: [{ role: "system", content: system }, { role: "user", content: user }], response_format: { type: "json_schema", json_schema: schema }, temperature: 0, max_tokens: 2500 });
          return answer(r);
        } catch (e) { console.error(JSON.stringify({ event: "ai_failed", message: String(e?.message ?? e).slice(0, 200) })); blocked = true; return null; }
      },
      known: async (c) => (base ? { name: base.name, brand: base.brand, kind: base.kind } : this.known(c)),
    });
    const body = { code, ...found, checked_at: new Date().toISOString().slice(0, 10) };
    console.log(JSON.stringify({ event: "lookup", code, status: found.status, searches, blocked, ms: Date.now() - started }));
    // Une panne ou un quota atteint n'est pas une reponse: rien n'est garde.
    if (found.status in KEEP && !(blocked && found.status !== "found")) {
      this.ctx.storage.sql.exec("INSERT INTO product VALUES(?, ?, ?, ?) ON CONFLICT(code) DO UPDATE SET body = excluded.body, status = excluded.status, at = excluded.at", code, JSON.stringify(body), found.status, Date.now());
    } else if (blocked && found.status === "nothing") body.status = "unavailable";
    return body;
  }

  /** Nom deja connu d'une base ouverte: une recherche par nom trouve plus qu'une par code. */
  async known(code) {
    const r = await fetch(`https://barcode.tn3w.dev/api/gtin/${code}?fields=name,brand,derived`, { headers: { "User-Agent": AGENT }, signal: AbortSignal.timeout(6000) }).catch(() => null);
    if (r?.ok) { const p = await r.json().catch(() => null); if (p?.name) return { name: String(p.name).slice(0, 160), brand: p.brand ? String(p.brand).slice(0, 80) : null, kind: shelf(p.derived?.category?.id) }; }
    const o = await fetch(`https://search.openfoodfacts.org/search?q=code:${code}&page_size=1&fields=product_name,brands`, { headers: { "User-Agent": AGENT }, signal: AbortSignal.timeout(6000) }).catch(() => null);
    const h = o?.ok ? (await o.json().catch(() => null))?.hits?.[0] : null;
    return h?.product_name ? { name: String(h.product_name).slice(0, 160), brand: h.brands?.[0] ? String(h.brands[0]).replace(/^\w\w:/, "") : null } : null;
  }

  async page(u) {
    const get = (url) => fetch(url, { headers: { "User-Agent": AGENT, Accept: "text/html" }, redirect: "follow", signal: AbortSignal.timeout(8000) }).catch(() => null);
    const sql = this.ctx.storage.sql;
    let robots = sql.exec("SELECT body, at FROM robots WHERE host = ?", u.host).toArray()[0];
    if (!robots || Date.now() - robots.at > 7 * DAY) {
      const r = await get(`https://${u.host}/robots.txt`);
      // Pas de fichier (4xx): tout est permis. Pas de reponse: on ne sait pas, on n'insiste pas.
      if (!r || r.status >= 500) return null;
      robots = { body: r.ok ? (await text(r, 100_000)).slice(0, 100_000) : "", at: Date.now() };
      sql.exec("INSERT INTO robots VALUES(?, ?, ?) ON CONFLICT(host) DO UPDATE SET body = excluded.body, at = excluded.at", u.host, robots.body, robots.at);
    }
    if (!allowed(robots.body, u.pathname + u.search)) return null;
    const r = await get(u.href);
    if (!r?.ok || !/html/i.test(r.headers.get("content-type") ?? "")) return null;
    return { html: await text(r, 1_500_000) };
  }
}

/** Les modeles rendent leur JSON de trois facons differentes. */
export function answer(r) {
  const v = r?.response ?? r?.choices?.[0]?.message?.content;
  if (v && typeof v === "object") return v;
  const s = String(v ?? ""), a = s.indexOf("{"), b = s.lastIndexOf("}");
  try { return a >= 0 && b > a ? JSON.parse(s.slice(a, b + 1)) : null; } catch { return null; }
}

/** L'adresse IP ne sert qu'a la limite du jour, sous une forme illisible, effacee le lendemain. */
async function who(request, env) {
  const bytes = new TextEncoder().encode(`${new Date().toISOString().slice(0, 10)}|${env.IP_SALT}|${request.headers.get("CF-Connecting-IP") ?? ""}`);
  return "ip:" + [...new Uint8Array(await crypto.subtle.digest("SHA-256", bytes))].slice(0, 12).map((b) => b.toString(16).padStart(2, "0")).join("");
}

/** Photo d'un produit ou d'un fruit. Elle est lue en memoire, jamais gardee ni ecrite dans un journal. */
const PHOTO_MAX = 450_000;
async function photo(request, env, url) {
  if (!/^image\/jpeg/i.test(request.headers.get("content-type") ?? "")) return json({ error: "jpeg" }, 415);
  if (Number(request.headers.get("content-length") ?? 0) > PHOTO_MAX) return json({ error: "size" }, 413);
  if (!env.IP_SALT) return json({ error: "not_configured" }, 503);
  const bytes = new Uint8Array(await request.arrayBuffer());
  if (bytes.length > PHOTO_MAX) return json({ error: "size" }, 413);
  if (bytes[0] !== 0xff || bytes[1] !== 0xd8) return json({ error: "jpeg" }, 415);
  const budget = env.BUDGET.getByName("budget");
  if (!(await budget.take("photo:" + (await who(request, env)), 1, Number(env.PHOTO_IP_DAILY)))) return json({ error: "limit" }, 429);
  if (!(await budget.take("photo", 1, Number(env.PHOTO_DAILY)))) return json({ error: "limit" }, 429);
  try {
    const data = `data:image/jpeg;base64,${bytes.toBase64 ? bytes.toBase64() : btoa(Array.from({ length: Math.ceil(bytes.length / 8192) }, (_, i) => String.fromCharCode(...bytes.subarray(i * 8192, i * 8192 + 8192))).join(""))}`;
    const p = await identify(data, url.searchParams.get("text"), async (system, image, schema) => {
      const r = await env.AI.run(env.MODEL, { messages: [{ role: "system", content: system }, { role: "user", content: [{ type: "text", text: "What is this product?" }, { type: "image_url", image_url: { url: image } }] }], response_format: { type: "json_schema", json_schema: schema }, temperature: 0, max_tokens: 400 });
      return answer(r);
    }, reader(env));
    return p ? json(p) : json({ error: "unreadable" }, 422);
  } catch (e) {
    console.error(JSON.stringify({ event: "photo_failed", message: String(e?.message ?? e).slice(0, 200) }));
    return json({ error: "unavailable" }, 503);
  }
}

/** Un fichier du catalogue. Absent: null. En panne: une erreur, jamais un faux "absent". */
const reader = (env) => async (path) => {
  for (let k = 0; k < 2; k++) {
    try {
      const packed = path.endsWith(".gz");
      const r = await env.ASSETS.fetch(new Request("https://catalog" + path));
      if (r.status === 404) return null;
      if (r.ok) return packed ? await new Response(r.body.pipeThrough(new DecompressionStream("gzip"))).json() : await r.json();
    } catch { /* un deuxieme essai */ }
  }
  throw new Error("catalogue " + path);
};
const down = (e) => { console.error(JSON.stringify({ event: "catalog_failed", message: String(e?.message ?? e).slice(0, 200) })); return json({ error: "unavailable" }, 503); };

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (request.method === "POST" && url.pathname === "/v1/identify") return photo(request, env, url);
    if (request.method !== "GET") return json({ error: "method" }, 405);
    if (url.pathname === "/health") {
      const used = await env.BUDGET.getByName("budget").used("search");
      const about = await reader(env)("/about.json").catch(() => null);
      return json({ ok: true, searches_today: used, limit: Number(env.DAILY_SEARCHES), key: Boolean(env.SERPER_API_KEY), catalog: about?.total ?? 0, countries: Object.keys(about?.countries ?? {}).length, date: about?.date ?? null });
    }
    // Recherche par nom dans le catalogue: gratuite, sans compteur.
    if (url.pathname === "/v1/search") {
      const q = (url.searchParams.get("q") ?? "").slice(0, 200), kind = url.searchParams.get("kind");
      if (q.trim().length < 2) return json({ error: "query" }, 400);
      return byName(q, reader(env), { kind, limit: 12 }).then((products) => json({ products }, 200, 3600), down);
    }
    // Le catalogue seul, jamais de recherche payee: pour une photo propre ou une liste.
    const c = url.pathname.match(/^\/v1\/catalog\/(\d{8,14})$/);
    if (c) {
      return byCode(c[1], reader(env)).then((p) => (p ? json(p, 200, 86_400) : json({ error: "not_found" }, 404)), down);
    }
    const m = url.pathname.match(/^\/v1\/product\/(\d{8,14})$/);
    if (!m) return json({ error: "not_found" }, 404);
    const code = normalize(m[1]);
    if (!code) return json({ error: "barcode" }, 400);
    try {
      const shop = await byCode(code, reader(env)).catch(() => null);
      if (shop?.status === "found") return json(shop, 200, 86_400);
      const box = env.PRODUCTS.getByName("p" + (Number(code.slice(-6)) % SHARDS));
      const saved = await box.saved(code);
      // Une ancienne reponse "rien trouve" ne cache pas une fiche arrivee depuis dans le catalogue.
      if (saved && (!shop || saved.name)) return json(join(shop, saved), 200, 86_400);
      // Medicament ou menager: le catalogue suffit, la recherche web n'y gagne presque rien.
      if (shop && ["medicine", "household"].includes(shop.kind)) return json(shop, 200, 86_400);
      if (!env.SERPER_API_KEY || !env.IP_SALT) return shop ? json(shop) : json({ error: "not_configured" }, 503);
      if (!(await env.BUDGET.getByName("budget").take(await who(request, env), 1, Number(env.IP_DAILY)))) return shop ? json(shop) : json({ error: "limit", code }, 429);
      const p = join(shop, await box.lookup(code, shop && { name: shop.name, brand: shop.brand, kind: shop.kind }));
      return json(p, p.status === "unavailable" ? 503 : 200);
    } catch (e) {
      console.error(JSON.stringify({ event: "error", code, message: String(e?.message ?? e).slice(0, 200) }));
      return json({ error: "server" }, 500);
    }
  },
};
