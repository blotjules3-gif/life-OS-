// Essai depuis ce Mac, avec le vrai code du serveur, avant de deployer.
//   node try.mjs <modele> <code> [code...]      cles lues dans l'environnement
import { AGENT, allowed, find, normalize, shelf } from "./lookup.js";
const [model, ...codes] = process.argv.slice(2), E = process.env;
let searches = 0, ai = 0;
// Recherches et pages gardees sur le disque: comparer deux modeles ne coute rien de plus.
import { createHash } from "node:crypto"; import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
const dir = E.CACHE ?? "/tmp/yuko-try"; mkdirSync(dir, { recursive: true });
const kept = async (key, make) => { const f = `${dir}/${createHash("sha1").update(key).digest("hex")}.json`; if (existsSync(f)) return JSON.parse(readFileSync(f, "utf8")); const v = await make(); writeFileSync(f, JSON.stringify(v)); return v; };
const get = (u) => fetch(u, { headers: { "User-Agent": AGENT, Accept: "text/html" }, signal: AbortSignal.timeout(8000) }).catch(() => null);
const io = (log) => ({
  trace: (x) => log.push('  nom ' + JSON.stringify(x)),
  search: (q, gl, hl) => kept(`s|${q}|${gl}`, async () => { searches++; const r = await fetch("https://google.serper.dev/search", { method: "POST", headers: { "X-API-KEY": E.SERPER, "Content-Type": "application/json" }, body: JSON.stringify({ q, gl, hl, num: 10 }) }); const o = ((await r.json()).organic ?? []); log.push(`? ${q} -> ${o.length}`); return o.map((x) => ({ title: x.title ?? "", link: x.link ?? "", snippet: x.snippet ?? "" })); }),
  page: (u) => kept(`p|${u.href}`, async () => { const t = await get(`https://${u.host}/robots.txt`); if (!t || !allowed(t.ok ? await t.text() : "", u.pathname + u.search)) { log.push(`  robots non ${u.host}`); return null; } const r = await get(u.href); log.push(`  ${r?.status ?? 0} ${u.host}`); return r?.ok ? { html: (await r.text()).slice(0, 1.5e6) } : null; }),
  ai: async (system, user, schema) => { ai++; const t0 = Date.now(); const r = await (await fetch(`https://api.cloudflare.com/client/v4/accounts/${E.CF_ACC}/ai/run/${model}`, { method: "POST", headers: { "X-Auth-Email": E.CF_MAIL, "X-Auth-Key": E.CF_KEY, "Content-Type": "application/json" }, body: JSON.stringify({ messages: [{ role: "system", content: system }, { role: "user", content: user }], response_format: { type: "json_schema", json_schema: schema }, temperature: 0, max_tokens: 2500 }) })).json(); if (!r.success) { log.push("  IA " + JSON.stringify(r.errors).slice(0, 160)); return null; } log.push(`  IA ${((Date.now() - t0) / 1000).toFixed(1)}s ${JSON.stringify(r.result?.usage ?? {}).slice(0, 90)}`); const v = r.result?.response ?? r.result?.choices?.[0]?.message?.content; if (typeof v === "object") return v; const s = String(v ?? ""); try { return JSON.parse(s.slice(s.indexOf("{"), s.lastIndexOf("}") + 1)); } catch { log.push("  IA JSON abime " + s.slice(0, 80)); return null; } },
  known: (c) => kept(`k2|${c}`, async () => { const r = await fetch(`https://barcode.tn3w.dev/api/gtin/${c}`, { headers: { "User-Agent": AGENT } }).catch(() => null); const p = r?.ok ? await r.json() : null; return p?.name ? { name: p.name, brand: p.brand ?? null, kind: shelf(p.derived?.category?.id) } : null; }),
});
const n = {};
await Promise.all(Array.from({ length: 3 }, async () => { for (let c; (c = codes.shift()); ) {
  const k = normalize(c), log = [], t = Date.now(); if (!k) { console.log(c, "code refuse"); continue; }
  const r = await find(k, io(log)); n[r.status] = (n[r.status] ?? 0) + 1;
  console.log(`${c} ${r.status} ${((Date.now() - t) / 1000).toFixed(0)}s | ${r.name} [${r.brand}] ${r.kind} ${r.category} | ${JSON.stringify(r.nutriments)} | ${(r.ingredients ?? "").slice(0, 70)} | ${r.source}` + (E.LOG ? "\n   " + log.join("\n   ") : ""));
} }));
console.log(n, "recherches", searches, "IA", ai);
