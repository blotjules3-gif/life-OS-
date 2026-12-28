// node --test test.mjs   (aucun reseau, aucune cle)
import test from "node:test";
import assert from "node:assert/strict";
import { allowed, basisOf, checked, complete, cues, excerpt, find, fold, normalize, plain, region, safeURL, shelf, structured, written } from "./lookup.js";
import { SHARDS, WORDS, byCode, byName, fnv, identify, join, words } from "./catalog.js";

test("seuls les vrais codes de produits passent", () => {
  assert.equal(normalize("4901002151850"), "4901002151850");
  assert.equal(normalize("0028400090896".slice(1)), normalize("0028400090896"));
  assert.equal(normalize("04971896667928"), "4971896667928");
  for (const bad of ["4901002151851", "123", "abc", "2011111011296", "9782253122111", "", null, "49010021518500000"]) assert.equal(normalize(bad), null, String(bad));
});

test("le pays du code choisit la langue", () => {
  assert.equal(region("4901002151850").hl, "ja");
  assert.equal(region("7899347620162").gl, "br");
  assert.equal(region("7790314080159").gl, "ar");
  assert.equal(region("0028400090896").gl, "us");
});

test("une valeur absente de la page est jetee", () => {
  const page = "豆腐\n原材料名 大豆、凝固剤\n100g当たり エネルギー 72kcal 脂質 4.2g";
  const r = checked({ ingredients: "大豆、凝固剤", kcal: 72, fat: 4.2, saturatedFat: 0.9, sugars: 0, salt: 0, basis: 100 }, page);
  assert.equal(r.ingredients, "大豆、凝固剤");
  assert.deepEqual([r.nutriments.kcal, r.nutriments.fat, r.nutriments.saturatedFat, r.nutriments.sugars, r.nutriments.salt], [72, 4.2, null, null, null]);
  assert.equal(checked({ ingredients: "huile de palme, noisettes" }, page).ingredients, null);
});

test("la portion est ramenee a 100 g, meme si l'IA dit 100", () => {
  const oil = "九鬼 胡麻油\n大さじ1杯(14g)当たり エネルギー 126kcal 脂質 14.0g";
  assert.equal(checked({ kcal: 126, fat: 14, basis: 100 }, oil).nutriments.fat, 100);
  assert.equal(checked({ kcal: 126, fat: 14, basis: 100 }, "胡麻油 エネルギー 126kcal 脂質 14g", true).nutriments, null, "le Japon ne dit pas la quantité : on ne parie pas");
  assert.equal(checked({ kcal: 394 }, "Énergie 394 kcal").nutriments.kcal, 394);
  const us = "Serving size 1 bar (40g)\nCalories 200\nSodium 80mg";
  const r = checked({ kcal: 200, salt: 80, basis: 40 }, us).nutriments;
  assert.equal(r.kcal, 500); assert.equal(r.salt, 0.5);
  assert.equal(basisOf(fold("Valeurs pour 100 g, portion 30 g")), 100);
  assert.equal(basisOf(fold("Énergie 394 kcal")), null);
});

test("les glucides nets japonais ne sont pas des sucres", () => {
  const t = "100g当たり エネルギー450kcal 炭水化物70.4g 糖質63.4g 食物繊維7.0g";
  assert.equal(checked({ kcal: 450, carbohydrates: 70.4, sugars: 63.4 }, t).nutriments.sugars, null);
  assert.equal(checked({ kcal: 450, sugars: 12 }, "100g当たり エネルギー450kcal 糖質63g 糖類12g").nutriments.sugars, 12);
});

test("un tableau impossible est refuse", () => {
  assert.equal(checked({ kcal: 50, sugars: 90, proteins: 80 }, "per 100 g energy 50 kcal sugars 90 g protein 80 g").nutriments, null);
  assert.equal(checked({ kcal: 552, fat: 31, saturatedFat: 33 }, "per 100 g energy 552 fat 31 saturated 33").nutriments.saturatedFat, null);
});

test("texte d'une page", () => {
  assert.equal(plain("<h1>A&eacute;</h1><script>x=1</script><p>B &#39;c&#39;</p>"), "Aé\nB 'c'");
  assert.match(structured('<script type="application/ld+json">{"@graph":[{"@type":"Product","name":"Tofu","gtin13":"4901"}]}</script>'), /Tofu\n4901/);
  assert.equal(structured('<script type="application/ld+json">{abime</script>'), "");
  assert.ok(written("S&B 牛丼", "Ｓ＆Ｂ どんぶり党 牛丼"));
  assert.ok(!written("Nutella", "Chaussures de sport"));
  const long = "menu\n".repeat(3000) + "Ingrédients : lait\n" + "pied\n".repeat(3000);
  assert.ok(excerpt(long).includes("Ingrédients : lait") && excerpt(long).length <= 6000);
  assert.ok(cues("Zutaten Nährwerte kcal") >= 2);
});

test("un site qui refuse l'IA n'est pas lu", () => {
  assert.equal(allowed("User-agent: GPTBot\nDisallow: /\n\nUser-agent: *\nAllow: /", "/item/1"), false);
  assert.equal(allowed("User-agent: *\nDisallow: /cart\nAllow: /cart/ok", "/cart/ok/1"), true);
  assert.equal(allowed("User-agent: *\nDisallow: /search*q=", "/search?q=1"), false);
  assert.equal(allowed("User-agent: *\nDisallow:", "/x"), true);
  assert.equal(allowed("", "/x"), true);
});

test("seulement des pages publiques", () => {
  for (const bad of ["http://a.com/", "https://localhost/", "https://10.0.0.1/", "https://u:p@a.com/", "https://a.com:8443/", "https://x.internal/", "https://a.com/f.pdf", "javascript:1", "https://www.facebook.com/x"]) assert.equal(safeURL(bad), null, bad);
  assert.equal(safeURL("https://a.com/p?id=1&srsltid=x").href, "https://a.com/p?id=1");
  assert.ok(safeURL("https://www.kewpie.co.jp/p/1"));
});

const ok = (o) => ({ is_product: true, name: "", brand: "", kind: "food", category_en: "tofu", ingredients: "", ...o });

test("parcours complet: nom par le code, puis page du fabricant", async () => {
  const asked = [];
  const r = await find("4971896667928", {
    known: async () => null,
    search: async (q) => { asked.push(q); return asked.length === 1 ? [{ title: "京のもめん 4971896667928", link: "https://refuse.jp/1", snippet: "豆腐" }] : [{ title: "京のもめん", link: "https://maker.jp/p", snippet: "" }]; },
    page: async (u) => (u.hostname === "maker.jp" ? { html: "<h1>京都タンパク 京のもめん</h1><p>原材料名 大豆、凝固剤</p><p>栄養成分 100g当たり エネルギー72kcal 飽和脂肪酸0.7g 糖類0.5g 食塩相当量0.1g</p>" } : null),
    ai: async (system) => (system.startsWith("You name") ? { found: true, name: "京のもめん", brand: "", kind: "food", category_en: "tofu" } : ok({ name: "京のもめん", ingredients: "大豆、凝固剤", kcal: 72, saturatedFat: 0.7, sugars: 0.5, salt: 0.1 })),
  });
  assert.equal(r.status, "found"); assert.equal(r.source, "https://maker.jp/p"); assert.ok(asked[1].includes("原材料"));
});

test("des resultats sans le code ne nomment rien", async () => {
  let n = 0;
  const r = await find("4971896667928", { known: async () => null, search: async () => (n++, [{ title: "Numéro de téléphone", link: "https://a.com/", snippet: "0497" }]), page: async () => null, ai: async () => { throw new Error("pas d'IA ici"); } });
  assert.equal(r.status, "nothing"); assert.equal(n, 1, "pas de deuxième recherche payée pour rien");
});

test("une page d'un autre produit n'est pas utilisee", async () => {
  const r = await find("4971896667928", {
    known: async () => ({ name: "Tofu Kyoto Momen", brand: "Kyotanpaku", kind: "food" }),
    search: async () => [{ title: "x 4971896667928", link: "https://a.com/", snippet: "" }],
    page: async () => ({ html: "<p>Ingredients: sugar</p><p>Nutrition 100 kcal</p>" }), ai: async () => ok({ ingredients: "sugar" }),
  });
  assert.equal(r.ingredients, null); assert.equal(r.status, "partial"); assert.equal(r.name, "Tofu Kyoto Momen");
});

test("quota atteint: indisponible, pas absent", async () => {
  const r = await find("4971896667928", { known: async () => null, search: async () => null, page: async () => null, ai: async () => null });
  assert.equal(r.status, "unavailable");
});

test("assez pour une note", () => {
  assert.ok(complete({ kind: "cosmetic", ingredients: "aqua" }));
  assert.ok(!complete({ kind: "food", ingredients: "a", nutriments: { kcal: 1, sugars: 1, saturatedFat: null, salt: 1 } }));
  assert.equal(shelf("fb-1-1"), "drink"); assert.equal(shelf("hb-3-2"), "cosmetic"); assert.equal(shelf("hg-13-7"), "other"); assert.equal(shelf(null), null);
});

// ---------------------------------------------------------------- catalogue des magasins

const SHOP = { "5607780042500": ["Suplemento Prozis Creatina 150g", "PROZIS", "supplement", "https://x.pt/a.jpg", null, null, "https://www.auchan.pt/a", "PT", null, null, "Creatina", "www.auchan.pt"],
  "5604321027057": ["Bolachas Marinheiras Sem Sal 200g", "CEM PORCENTO", "food", "https://x.pt/b.jpg", "Farinha de TRIGO, azeite", [417, 12, 1.8, 64.1, 2.2, 0, 12, 6.3], "https://www.auchan.pt/b", "PT"] };
const disk = async (path) => {
  const [, d, n] = /^\/(c|w)\/(\d+)\.json$/.exec(path) ?? [];
  if (d === "c") return Object.fromEntries(Object.entries(SHOP).filter(([g]) => Number(g) % SHARDS === Number(n)));
  const out = {};
  for (const [g, r] of Object.entries(SHOP)) for (const w of words(`${r[1]} ${r[0]}`)) if (fnv(w) % WORDS === Number(n)) (out[w] ??= []).push([g, r[0], r[1], r[2]]);
  return out;
};

test("le catalogue rend la fiche du magasin par code-barres", async () => {
  const p = await byCode("5604321027057", disk);
  assert.equal(p.status, "found"); assert.equal(p.nutriments.saturatedFat, 1.8); assert.equal(p.image, "https://x.pt/b.jpg");
  assert.equal((await byCode("5607780042500", disk)).status, "partial");
  assert.equal(await byCode("5601312508007", disk), null);
});

test("le catalogue retrouve un produit par son nom, meme mal ecrit", async () => {
  assert.equal((await byName("PROZIS Creatine 150 g", disk))[0].code, "5607780042500");
  assert.equal((await byName("bolacha marinheiras cem porcento", disk))[0].code, "5604321027057");
  assert.equal((await byName("PROZIS Creapure CREATINE used by top premium advanced quality", disk))[0].code, "5607780042500", "les slogans du paquet ne cachent pas le produit");
  assert.deepEqual(await byName("shampooing doux", disk), []);
});

test("le web complete la fiche du magasin sans rien effacer", async () => {
  const shop = await byCode("5607780042500", disk);
  const p = join(shop, { name: "Autre nom", status: "partial", ingredients: "Creatina mono-hidratada", nutriments: null, source: "https://prozis.com/x" });
  assert.equal(p.name, "Suplemento Prozis Creatina 150g"); assert.equal(p.ingredients, "Creatina mono-hidratada"); assert.equal(p.image, "https://x.pt/a.jpg");
  assert.equal(join(shop, { status: "nothing", name: null }), shop);
});

test("meme decoupage des mots que le constructeur du catalogue (Python)", () => {
  assert.deepEqual(words("Açúcar Mlékárna ŁOMŻA 200g 100"), ["acucar", "mlekarna", "lomza", "200g"]);
  assert.deepEqual(words("緑茶飲料"), ["緑茶", "茶飲", "飲料"]);
  assert.equal(fnv("creatina"), 1264903740);
  assert.equal(fnv("緑茶"), 2323715868);
});

test("les accents portugais ecrits en HTML sont gardes", () => {
  assert.equal(plain("<p>N&atilde;o &Oacute;leo prote&ccedil;&otilde;es</p>"), "Não Óleo proteções");
});

test("une panne du catalogue n'est pas un produit absent", async () => {
  await assert.rejects(byName("creatina prozis", async () => { throw new Error("panne"); }));
});

test("une photo de paquet propose les fiches qui y ressemblent, un fruit n'en propose pas", async () => {
  const pack = await identify("data:", "PROZIS", async () => ({ type: "packaged", name: "Creatine Creapure 150g", brand: "Prozis", name_fr: "créatine", name_en: "creatine", kind: "supplement", confidence: 0.9 }), disk);
  assert.equal(pack.products[0].code, "5607780042500");
  const fruit = await identify("data:", null, async () => ({ type: "fresh", name: "Banana", brand: "", name_fr: "banane", name_en: "banana", kind: "food", confidence: 0.97 }), disk);
  assert.equal(fruit.name_fr, "banane"); assert.deepEqual(fruit.products, []);
  assert.equal(await identify("data:", null, async () => null, disk), null);
});
