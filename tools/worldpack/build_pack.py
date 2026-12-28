#!/usr/bin/env python3
"""Etape 2: LifeOS/Resources/worldfood.sqlite, les aliments les plus scannes du monde, pour noter
SANS RESEAU (avion, roaming coupe). Donnees Open Food Facts, licence ODbL.
    python3 tools/worldpack/build_pack.py kept.tsv.gz [scans minimum] [produits par pays]

Pas la liste d'ingredients (trop lourde): seulement ce que la note utilise.
"""
import collections, datetime, gzip, pathlib, re, sqlite3, sys

OUT = pathlib.Path(__file__).resolve().parents[2] / "LifeOS/Resources/worldfood.sqlite"
SRC = pathlib.Path(__file__).resolve().parents[2] / "LifeOS/Services"
# Toutes les etiquettes que le code de note regarde: lues dans le code, pour ne pas en oublier.
code = "".join((SRC / f).read_text() for f in ("ProductScore.swift", "ProductCatalog.swift", "ProductCompletion.swift"))
USED = set(re.findall(r'"(en:[a-z0-9-]+)"', code))
i = code.index("var alcoholDegree"); USED |= {"en:" + t for t in re.findall(r'"([a-z-]+)"', code[i:code.index("var isTobacco")])}
ORGANIC = {"en:organic", "en:eu-organic", "fr:ab-agriculture-biologique"}


def num(v, top):
    try:
        x = float(v)
    except ValueError:
        return None
    return x if 0 <= x <= top else None


def main(path, scans_min=1, per_country=100):
    scans_min, per_country = int(scans_min), int(per_country)
    rows, by_country = [], collections.defaultdict(list)
    with gzip.open(path, "rt", encoding="utf8", errors="replace") as f:
        head = f.readline().rstrip("\n").split("\t")
        at = {k: head.index(k) for k in head}
        for line in f:
            c = line.rstrip("\n").split("\t")
            if len(c) != len(head):
                continue
            g = lambda k: c[at[k]]
            code = g("code")
            if not code.isdigit() or not 7 < len(code) < 15 or not g("product_name").strip():
                continue
            kcal = num(g("energy-kcal_100g"), 950)
            if kcal is None:
                kj = num(g("energy_100g"), 4000)
                kcal = None if kj is None else kj / 4.184
            fat, carbs, sugars, sat = num(g("fat_100g"), 100), num(g("carbohydrates_100g"), 100), num(g("sugars_100g"), 100), num(g("saturated-fat_100g"), 100)
            sat = 0 if sat is None and fat == 0 else sat
            sugars = 0 if sugars is None and carbs == 0 else sugars
            salt = num(g("salt_100g"), 100)
            # Sans ces quatre valeurs, pas de note exacte: inutile hors ligne.
            if None in (kcal, sugars, sat, salt):
                continue
            tags = [t for t in g("categories_tags").split(",") if t]
            cats = [t for t in tags if t in USED] + [t for t in tags[-2:] if t not in USED]
            nutri = (g("nutriscore_score"), g("nutriscore_grade")) if g("nutriscore_grade") in "abcde" and g("nutriscore_grade") and re.fullmatch(r"-?\d+", g("nutriscore_score")) else ("", "")
            flags = (1 if g("has_ingr") else 0) | (2 if ORGANIC & set(g("labels_tags").split(",")) else 0)
            scans = int(g("unique_scans_n"))
            row = (int(code), len(code), " ".join(g("product_name").split())[:46], g("brands_en").split(",")[0].strip()[:30], cats, ",".join(a[3:] for a in g("additives_tags").split(",") if a),
                   nutri[1] or None, int(nutri[0]) if nutri[0] else None, int(g("nova_group")) if g("nova_group") in ("1", "2", "3", "4") else None,
                   flags, scans, [kcal, fat, sat, carbs, sugars, num(g("fiber_100g"), 100), num(g("proteins_100g"), 100), salt])
            for land in g("countries_tags").split(","):
                by_country[land].append((scans, len(rows)))
            rows.append(row)
    keep = {i for i, r in enumerate(rows) if r[10] >= scans_min}
    for land, l in by_country.items():
        l.sort(reverse=True)
        # Un petit pays a peu de scans: ses produits les plus vus entrent quand meme.
        keep |= {i for _, i in l[:per_country]} if land.startswith("en:") and len(l) >= 50 else set()
    OUT.unlink(missing_ok=True)
    db = sqlite3.connect(OUT)
    db.executescript("""PRAGMA page_size=4096; PRAGMA journal_mode=OFF;
        CREATE TABLE info(day TEXT, total INTEGER); CREATE TABLE tag(id INTEGER PRIMARY KEY, name TEXT); CREATE TABLE brand(id INTEGER PRIMARY KEY, name TEXT);
        CREATE TABLE food(code INTEGER PRIMARY KEY, digits INTEGER, name TEXT, brand INTEGER, tags TEXT, additives TEXT, grade TEXT, points INTEGER, nova INTEGER, flags INTEGER, n BLOB);""")
    ids, brands, day = {}, {}, datetime.date.today().isoformat()
    out = {}
    for i in keep:
        r = rows[i]
        # Huit valeurs sur 2 octets, au centieme (kcal a l'unite), 65535 = inconnu.
        blob = b"".join((65535 if v is None else min(65534, round(v * (1 if k == 0 else 100)))).to_bytes(2, "little") for k, v in enumerate(r[11]))
        tags = " ".join(str(ids.setdefault(t, len(ids) + 1)) for t in dict.fromkeys(r[4]))
        if r[0] not in out or r[10] > out[r[0]][0]:
            out[r[0]] = (r[10], (*r[:3], brands.setdefault(r[3], len(brands) + 1) if r[3] else None, tags or None, r[5] or None, *r[6:10], blob))
    db.executemany("INSERT INTO food VALUES(?,?,?,?,?,?,?,?,?,?,?)", (v[1] for v in out.values()))
    db.executemany("INSERT INTO tag VALUES(?,?)", ((v, k) for k, v in ids.items()))
    db.executemany("INSERT INTO brand VALUES(?,?)", ((v, k) for k, v in brands.items()))
    db.execute("INSERT INTO info VALUES(?,?)", (day, len(out)))
    db.commit(); db.execute("VACUUM"); db.close()
    print(f"{len(rows)} notables, {len(out)} gardes, {OUT.stat().st_size / 1e6:.1f} Mo")


if __name__ == "__main__":
    main(*sys.argv[1:])
