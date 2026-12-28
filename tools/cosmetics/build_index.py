#!/usr/bin/env python3
"""Fabrique LifeOS/Resources/cosmetics.sqlite : tous les cosmetiques connus, dans l'app.

Sources (licence ODbL, source citee dans l'app) :
  1. le fichier complet d'Open Beauty Facts ;
  2. hidden.json : cosmetiques absents de ce fichier ET de la recherche d'Open Beauty Facts,
     trouves par `find_hidden.py` ;
  3. names.tsv : noms lus sur la photo de face quand la base n'en a pas (`read_names.swift`).

    python3 tools/cosmetics/build_index.py <fichier.csv.gz> <hidden.json> <names.tsv>
Fichier du jour : https://static.openbeautyfacts.org/data/en.openbeautyfacts.org.products.csv.gz
"""
import csv, datetime, gzip, json, pathlib, re, sqlite3, sys, unicodedata

OUT = pathlib.Path(__file__).resolve().parents[2] / "LifeOS/Resources/cosmetics.sqlite"
FRANCE, NAME_FROM_PHOTO, NO_NAME = 1, 2, 4

# Mots francais pour des fiches ecrites en anglais, ou sans nom mais avec un rayon.
WORDS = {
    "shampoo": "shampoing shampooing", "conditioner": "apres shampoing", "toothpaste": "dentifrice", "mouthwash": "bain de bouche",
    "deodorant": "deodorant", "antiperspirant": "deodorant", "shower gel": "gel douche", "body wash": "gel douche", "soap": "savon",
    "hand cream": "creme mains", "face cream": "creme visage", "day cream": "creme jour", "night cream": "creme nuit",
    "moisturi": "creme hydratante", "body lotion": "lait corps", "lotion": "lait corps", "sunscreen": "creme solaire", "sun cream": "creme solaire",
    "lipstick": "rouge a levres", "lip balm": "baume levres", "mascara": "mascara", "foundation": "fond de teint", "nail polish": "vernis a ongles",
    "perfume": "parfum", "eau de toilette": "parfum", "hair dye": "coloration cheveux", "hair colo": "coloration cheveux", "hair mask": "masque cheveux",
    "face mask": "masque visage", "cleanser": "nettoyant visage", "micellar": "eau micellaire", "serum": "serum", "toner": "lotion tonique",
    "scrub": "gommage", "exfoliat": "gommage", "shaving": "rasage mousse a raser", "wipes": "lingettes", "baby": "bebe", "eyeshadow": "fard a paupieres",
    "concealer": "anticernes", "makeup remover": "demaquillant", "make up remover": "demaquillant", "body oil": "huile corps", "bath": "bain",
}

TOBACCO = re.compile(r" (cigarettes?|cigares?|tabac a rouler|rolling tobacco|fumer|smoking kills|marlboro|winston|chesterfield|lucky strike|gauloises|"
                     r"philip morris|rothmans|iqos|terea|heets|camel (filters?|blue|yellow|filtres?)|camel) ")


def fold(s):
    s = unicodedata.normalize("NFKD", s.lower().replace("œ", "oe").replace("æ", "ae"))
    return " ".join(re.sub(r"[^a-z0-9]+", " ", "".join(c for c in s if not unicodedata.combining(c))).split())


def clean(s):
    return " ".join((s or "").split())


def image(url, code):
    """'front_fr.5' quand le reste du lien se deduit du code ; sinon le lien entier."""
    if not url:
        return ""
    p = code.zfill(13)
    host = "https://images.openbeautyfacts.org/images/products/"
    base = f"{host}{p[:3]}/{p[3:6]}/{p[6:9]}/{p[9:]}/"
    m = re.fullmatch(re.escape(base) + r"((?:front|ingredients)_[a-z]{2}\.\d+)\.400\.jpg", url)
    return m.group(1) if m else url


def stamp(v):
    if not v:
        return 0
    return int(v) if str(v).isdigit() else int(datetime.datetime.fromisoformat(str(v).replace("Z", "+00:00")).timestamp())


def text(v):
    if isinstance(v, list):
        v = ", ".join(str(x).split(":", 1)[-1] if str(x)[:3] in ("xx:", "fr:", "en:") else str(x) for x in v)
    return clean(v)


def main(dump, hidden, names):
    csv.field_size_limit(10**9)
    read = {}
    for line in open(names, encoding="utf8"):
        c = line.rstrip("\n").split("\t")
        if len(c) == 3 and c[1] and not c[1].startswith("!"):
            read[c[0]] = (clean(c[1]), clean(c[2]))
    rows = {}

    def add(code, name, brand, qty, cats, countries, ingr, img, ingr_img, scans, modified):
        # 34009 : medicaments, notes ailleurs. Codes internes trop longs : pas des codes-barres.
        if not code.isdigit() or len(code) > 14 or code.startswith("34009") or code in rows:
            return
        cats = [c for c in cats if c not in ("en:non-food-products", "en:open-beauty-facts", "en:incorrect-product-type")]
        flags, extra = (FRANCE if "en:france" in countries else 0), ""
        name, brand, ingr = clean(name), clean(brand), clean(ingr)
        if not name and code in read:
            name, extra = read[code]
            flags |= NAME_FROM_PHOTO
        if not name:
            label = next((c.split(":", 1)[1].replace("-", " ") for c in reversed(cats) if c.startswith(("fr:", "en:"))), "")
            name = clean(f"{label.capitalize() or 'Cosmétique'} {brand.split(',')[0]}") if (label or brand) else "Cosmétique sans nom"
            flags |= NO_NAME
        hay = fold(" ".join([name, brand, extra, " ".join(c.split(":", 1)[-1] for c in cats)]))
        hay += "".join(" " + fr for en, fr in WORDS.items() if en in hay)
        # Des paquets de cigarettes sont deposes dans la base des cosmetiques.
        if TOBACCO.search(" " + hay + " ") and not ingr:
            return
        rows[code] = (code, name[:160], brand[:80], clean(qty)[:40], ",".join(cats)[:300], flags, scans, img, ingr_img, ingr[:4000], " " + hay, stamp(modified))

    for x in csv.DictReader(gzip.open(dump, "rt", encoding="utf8", errors="replace"), delimiter="\t", quoting=csv.QUOTE_NONE):
        g = lambda k: x.get(k) or ""
        add(g("code"), g("product_name"), g("brands_en"), g("quantity"), [c for c in g("categories_tags").split(",") if c], g("countries_tags"),
            g("ingredients_text"), image(g("image_url"), g("code")), image(g("image_ingredients_url"), g("code")), int(g("unique_scans_n") or 0), g("last_modified_t"))
    known = len(rows)
    for h in json.load(open(hidden)):
        code = h["code"]
        add(code, h.get("product_name_fr") or h.get("product_name"), text(h.get("brands")), h.get("quantity"), h.get("categories") or [], h.get("countries") or [],
            h.get("ingredients_text_fr") or h.get("ingredients_text"), image(h.get("image_front_url"), code), image(h.get("image_ingredients_url"), code), 1, h.get("last_modified_t"))
    if known < 60_000:
        sys.exit(f"{known} fiches seulement : fichier incomplet, rien n'est ecrit.")

    OUT.unlink(missing_ok=True)
    db = sqlite3.connect(OUT)
    db.executescript("""PRAGMA page_size=4096; PRAGMA journal_mode=OFF;
        CREATE TABLE info(day TEXT, total INTEGER);
        CREATE TABLE item(code TEXT PRIMARY KEY, name TEXT, brand TEXT, quantity TEXT, categories TEXT, flags INTEGER, scans INTEGER,
                          front TEXT, label TEXT, hay TEXT, modified INTEGER, rank INTEGER, ingredients TEXT) WITHOUT ROWID;""")
    # Les plus scannes en France d'abord : l'ordre de la liste « Beauté » sans recherche.
    # Rang : vendu en France 8, nom de la base 4, liste d'ingredients 2, nom lu sur photo 1. Sans nom : a la fin.
    rank = lambda r: r[5] & FRANCE if r[5] & NO_NAME else 8 * (r[5] & FRANCE) + (1 if r[5] & NAME_FROM_PHOTO else 4) + 2 * bool(r[9])
    db.executemany("INSERT INTO item VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)", ((*r[:9], r[10], r[11], rank(r), r[9]) for r in rows.values()))
    db.execute("CREATE INDEX browse ON item(rank DESC, scans DESC, code)")
    db.execute("INSERT INTO info VALUES(?,?)", (datetime.date.today().isoformat(), len(rows)))
    db.commit(); db.execute("VACUUM"); db.close()
    v = rows.values()
    print(f"{len(rows)} cosmetiques ({len(rows) - known} caches), {sum(r[5] & 1 for r in v)} en France, {sum(bool(r[5] & 2) for r in v)} noms lus sur photo, "
          f"{sum(bool(r[5] & 4) for r in v)} sans nom, {sum(bool(r[9]) for r in v)} avec ingredients, {OUT.stat().st_size / 1e6:.1f} Mo")


if __name__ == "__main__":
    main(*sys.argv[1:4])
