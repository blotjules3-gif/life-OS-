#!/usr/bin/env python3
"""Etape 1: lit le fichier complet d'Open Food Facts au fil de l'eau (environ 25 min, rien n'est
garde sur le disque a part le resultat) et garde les produits scannes au moins une fois.
    curl -sL https://static.openfoodfacts.org/data/en.openfoodfacts.org.products.csv.gz | gunzip | nice python3 tools/worldpack/filter.py kept.tsv.gz
"""
import gzip, sys

K = ("code product_name brands_en quantity categories_tags countries_tags labels_tags additives_tags nutriscore_score nutriscore_grade nova_group unique_scans_n image_url "
     "last_modified_t energy-kcal_100g energy_100g fat_100g saturated-fat_100g carbohydrates_100g sugars_100g fiber_100g proteins_100g salt_100g allergens_tags").split()
f = sys.stdin.buffer
H = f.readline().decode().rstrip("\n").split("\t")
I = [H.index(k) for k in K]
ing, us, n, kept = H.index("ingredients_text"), H.index("unique_scans_n"), 0, 0
with gzip.open(sys.argv[1], "wt", compresslevel=3) as o:
    o.write("\t".join(K + ["has_ingr"]) + "\n")
    for l in f:
        c = l.decode("utf8", "replace").rstrip("\n").split("\t")
        n += 1
        if len(c) < len(H) or not c[us]:
            continue
        o.write("\t".join([c[i] for i in I] + ["1" if c[ing].strip() else ""]) + "\n")
        kept += 1
print(n, "fiches lues,", kept, "gardees")
