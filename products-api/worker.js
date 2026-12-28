// Serveur Yuko: un code-barres absent des bases -> recherche web, lecture des pages, controle,
// et la reponse est gardee pour tout le monde. Voir README.md.
import { DurableObject } from "cloudflare:workers";
import { AGENT, allowed, find, normalize, shelf } from "./lookup.js";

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

  async lookup(code) {
    const old = this.saved(code);
    if (old) return old;
    if (!this.running.has(code)) this.running.set(code, this.search(code).finally(() => this.running.delete(code)));
    return this.running.get(code);
  }

  async search(code) {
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
      known: (c) => this.known(c),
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

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (request.method !== "GET") return json({ error: "method" }, 405);
    if (url.pathname === "/health") {
      const used = await env.BUDGET.getByName("budget").used("search");
      return json({ ok: true, searches_today: used, limit: Number(env.DAILY_SEARCHES), key: Boolean(env.SERPER_API_KEY) });
    }
    const m = url.pathname.match(/^\/v1\/product\/(\d{8,14})$/);
    if (!m) return json({ error: "not_found" }, 404);
    const code = normalize(m[1]);
    if (!code) return json({ error: "barcode" }, 400);
    try {
      const box = env.PRODUCTS.getByName("p" + (Number(code.slice(-6)) % SHARDS));
      const saved = await box.saved(code);
      if (saved) return json(saved, 200, 86_400);
      if (!env.SERPER_API_KEY || !env.IP_SALT) return json({ error: "not_configured" }, 503);
      if (!(await env.BUDGET.getByName("budget").take(await who(request, env), 1, Number(env.IP_DAILY)))) return json({ error: "limit", code }, 429);
      const p = await box.lookup(code);
      return json(p, p.status === "unavailable" ? 503 : 200);
    } catch (e) {
      console.error(JSON.stringify({ event: "error", code, message: String(e?.message ?? e).slice(0, 200) }));
      return json({ error: "server" }, 500);
    }
  },
};
