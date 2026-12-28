#!/usr/bin/env python3
"""Bases officielles americaines -> meme format que parse.py. A lancer la ou sont les .zip.
  official.py usda usda.zip sortie.jsonl.gz     (FoodData Central, aliments de marque, domaine public)
  official.py dsld dsld.zip sortie.jsonl.gz     (NIH Dietary Supplement Label Database, domaine public)"""
import gzip, json, re, sys, zipfile
from probe import gtins
from parse import check

def code(s):
    d = re.sub(r"\D", "", str(s or ""))
    if len(d) == 11: d = "0" + d
    if len(d) not in (12, 13, 14): return None
    d = d.zfill(14)[1:] if d.zfill(14)[0] == "0" else None
    return d if d and gtins(d) and d[:2] not in ("02", "20") and d[0] != "2" else None

DRINK = re.compile(r"soda|beverage|water|juice|drink|\btea\b|coffee|beer|wine|liquor|energy|smoothie", re.I)
SUPP = re.compile(r"supplement|vitamin|protein powder|sport", re.I)
PET = re.compile(r"\bpet\b|\bdog\b|\bcat\b", re.I)
def usda(z):
    f = z.open([n for n in z.namelist() if n.endswith(".json")][0]); dec = json.JSONDecoder(); buf, started = "", False
    ids = {1008: 0, 2047: 0, 1004: 1, 1258: 2, 1005: 3, 2000: 4, 1063: 4, 1093: 5, 1003: 6, 1079: 7}
    while True:
        b = f.read(1 << 22)
        if not b: break
        buf += b.decode("utf-8", "replace")
        if not started:
            a = buf.find("["); 
            if a < 0: continue
            buf, started = buf[a + 1:], True
        while True:
            buf = buf.lstrip(", \r\n\t")
            if not buf.startswith("{"): break
            try: o, e = dec.raw_decode(buf)
            except ValueError: break
            buf = buf[e:]
            g = code(o.get("gtinUpc"))
            if not g: continue
            v = [None] * 8
            for n in o.get("foodNutrients") or []:
                i = ids.get((n.get("nutrient") or {}).get("id")); a = n.get("amount")
                if i is not None and a is not None and v[i] is None: v[i] = round(a * 2.5 / 1000, 3) if i == 5 else round(a, 2)
            cat = o.get("brandedFoodCategory") or ""
            nut = check(dict(zip(("kcal", "fat", "sat", "carb", "sugar", "salt", "protein", "fiber"), v)))
            n = (o.get("description") or "").strip()
            if n.isupper(): n = n.capitalize()
            yield {"g": g, "n": n[:160], "b": o.get("brandName") or o.get("brandOwner"), "k": "pet" if PET.search(cat) else "supplement" if SUPP.search(cat) else "drink" if DRINK.search(cat) and "mix" not in cat.lower() else "food",
                   "i": None, "ing": (o.get("ingredients") or "").strip(" .")[:3000] or None, "nut": nut, "c": cat, "u": None, "s": "USDA FoodData Central", "d": o.get("modifiedDate") or o.get("publicationDate")}

MICRO = {"vitamin a": "vitamin-a", "vitamin d": "vitamin-d", "vitamin e": "vitamin-e", "vitamin b6": "vitamin-b6", "folate": "vitamin-b9", "folic acid": "vitamin-b9", "calcium": "calcium", "magnesium": "magnesium", "zinc": "zinc", "copper": "copper", "selenium": "selenium", "iodine": "iodine", "iron": "iron", "manganese": "manganese"}
def grams(q, unit, key):
    u = (unit or "").lower()
    if "dfe" in u or "rae" in u or "mcg" in u or "microgram" in u or "µg" in u: return q / 1e6
    if "mg" in u or "milligram" in u: return q / 1e3
    if u.startswith("gram"): return q
    if "iu" in u or "international" in u: return {"vitamin-a": q * .3e-6, "vitamin-d": q * .025e-6, "vitamin-e": q * .67e-3}.get(key)
def micros(act):
    """["Vitamin D3 5000 IU", "Zinc 15 mg"] -> grammes par portion, pour les actifs qui ont une limite officielle."""
    out = {}
    for a in act or []:
        m = re.match(r"(.*?)\s([\d.]+(?:e\+?\d+)?)\s*(\S.*)$", a)
        key = m and next((v for k, v in MICRO.items() if re.match(k + r"(?:\s?(?:d2|d3|3|2))?\b", m[1].lower())), None)
        v = key and "%" not in m[3] and grams(float(m[2]), m[3], key)
        if v and key not in out: out[key] = round(v, 9)
    return out or None

def dsld(z):
    for name in z.namelist():
        if not name.endswith(".json"): continue
        try: o = json.loads(z.read(name))
        except ValueError: continue
        g = code(o.get("upcSku"))
        if not g: continue
        act, mic, nested = [], {}, []
        for r in o.get("ingredientRows") or []:
            q = next((x for x in r.get("quantity") or [] if x.get("quantity")), None); nm = r.get("name") or ""
            act.append(nm + (f" {q['quantity']:g} {q.get('unit') or ''}".replace("Gram(s)", "g").replace("{Calories}", "kcal") if q and isinstance(q["quantity"], (int, float)) else ""))
            key = MICRO.get((r.get("ingredientGroup") or nm).lower())
            if key and q and isinstance(q["quantity"], (int, float)):
                v = grams(q["quantity"], q.get("unit"), key)
                if v: mic[key] = round(v, 9)
            nested += [x.get("name") for x in r.get("nestedRows") or [] if x.get("name")]
        other = [x.get("name") for x in (o.get("otheringredients") or {}).get("ingredients") or [] if x.get("name")]
        if not act and not other: continue
        facts = [a for a in act if not re.match(r"(?i)calories|total |sodium|dietary fiber|cholesterol|protein\b|sugars", a)]
        yield {"g": g, "n": (o.get("fullName") or "")[:160], "b": o.get("brandName"), "k": "supplement", "i": None,
               "ing": ", ".join(re.sub(r" [\d.]+ \S+$", "", a) for a in facts[:60] + nested[:40]) + ("; " + ", ".join(other) if other else ""), "nut": None, "act": facts[:40], "m": mic or None,
               "c": (o.get("productType") or {}).get("langualCodeDescription"), "u": f"https://dsld.od.nih.gov/label/{o.get('id')}", "s": "NIH DSLD", "d": o.get("entryDate"), "off": bool(o.get("offMarket"))}

if __name__ == "__main__":
    n = f = i = 0; ex = None
    with gzip.open(sys.argv[3], "wt", encoding="utf-8", compresslevel=6) as w:
        for r in {"usda": usda, "dsld": dsld}[sys.argv[1]](zipfile.ZipFile(sys.argv[2])):
            n += 1; f += bool(r["nut"]); i += bool(r["ing"]); w.write(json.dumps(r, ensure_ascii=False) + "\n")
            if n % 40000 == 7: print(json.dumps(r, ensure_ascii=False)[:700])
    print(sys.argv[1], n, "produits,", i, "avec ingredients,", f, "avec valeurs")
