#!/usr/bin/env python3
"""Fabrique LifeOS/Resources/bdpm_medicines.tsv depuis la base officielle des medicaments.

Source: Base de donnees publique des medicaments (ANSM, HAS, Assurance maladie),
https://base-donnees-publique.medicaments.gouv.fr/telechargement
Reutilisation libre, en citant la source et la date. A relancer de temps en temps:
    python3 tools/bdpm/build_index.py

Une ligne par medicament: code CIS, nom, forme, voies, laboratoire, drapeaux, principes
actifs avec leur dose, codes-barres (sans le debut 34009).
Drapeaux: c = commercialise, h = homeopathie, e = autorisation europeenne (la base ne
donne pas sa liste d'excipients).
"""
import collections, datetime, pathlib, sys, urllib.request

BASE = "https://base-donnees-publique.medicaments.gouv.fr/download/file/"
OUT = pathlib.Path(__file__).resolve().parents[2] / "LifeOS/Resources/bdpm_medicines.tsv"


def rows(name, columns):
    req = urllib.request.Request(BASE + name, headers={"User-Agent": "ProductApp - iOS - 1.0"})
    raw = urllib.request.urlopen(req, timeout=60).read()
    # Les trois fichiers n'ont pas le meme encodage.
    try:
        text = raw.decode("utf-8")
    except UnicodeDecodeError:
        text = raw.decode("cp1252")
    out = [[c.strip() for c in l.split("\t")] for l in text.splitlines() if l.strip()]
    bad = [r for r in out if len(r) < columns]
    if len(out) < 10_000 or bad:
        sys.exit(f"{name}: format inattendu ({len(out)} lignes, {len(bad)} trop courtes). Rien n'est ecrit.")
    return out


actives = collections.defaultdict(dict)
for r in rows("CIS_COMPO_bdpm.txt", 8):
    cis, substance, dose, kind, link = r[0], r[3], r[4], r[6], r[7]
    # FT = fraction therapeutique: la dose utile, elle remplace la ligne du sel.
    if kind == "FT" or link not in actives[cis]:
        actives[cis][link] = f"{substance} {dose}".strip()

codes = collections.defaultdict(list)
for r in rows("CIS_CIP_bdpm.txt", 7):
    if r[6].startswith("34009") and len(r[6]) == 13:
        codes[r[0]].append(r[6][5:])

lines = []
for r in rows("CIS_bdpm.txt", 11):
    cis, name, form, routes, procedure, state, holder = r[0], r[1], r[2], r[3], r[5], r[6], r[10]
    flags = ("c" if state == "Commercialisée" else "") + ("h" if "homéo" in procedure else "") + ("e" if "centralisée" in procedure and "dé" not in procedure[:14] else "")
    lines.append("\t".join([cis, " ".join(name.split()), " ".join(form.split()), routes, holder, flags,
                            "; ".join(dict.fromkeys(actives[cis].values()))[:300], " ".join(codes[cis])]))
OUT.write_text(f"#{datetime.date.today().isoformat()}\n" + "\n".join(lines) + "\n", encoding="utf-8")
print(f"{len(lines)} medicaments, {sum(map(len, codes.values()))} codes-barres, {OUT.stat().st_size // 1024} Ko")
