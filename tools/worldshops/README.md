# Catalogue des magasins du monde

Demande de Theo (28 dec. 2026): les produits des supermarches de chaque pays, avec code-barres, photo propre, ingredients et note.

1. `candidates.txt` -> `probe.py`: teste 679 magasins (114 pays ou territoires): robots.txt, plan du site, codes, ingredients. Robot declare
   (`ProductLookupBot/1.0`). Un site qui refuse les robots, ou les robots d'IA, n'est pas lu, et on ne contourne aucun blocage.
2. `shops.json` -> `crawl.py`: lit les fiches (plan du site, ou API publique VTEX) et garde le texte utile. Une requete a la fois par
   magasin (4 au Portugal). Arret et reprise sans perte. Champ `on`: machine qui le lit (`macbook`), ou `aucun` (rien d'utile ou refus).
   Sur le M2: `~/worldshops`, relancer avec `run-m2.sh`.
3. `parse.py`: texte -> type, ingredients, valeurs pour 100 g, en 30 langues. Une valeur sans quantite de reference est jetee.
4. `official.py`: USDA FoodData Central (438 618 aliments) et NIH DSLD (169 830 complements). Medicaments: `../worldmeds/`.
5. `build.py sortie --raw ... --official ... --meds ...`: tout reunit en petits fichiers (`c/` par code, `w/` par mot du nom).
6. Copier la sortie dans `products-api/catalog/`, puis `products-api/deploy.sh`.

Continente: les ingredients sont dans un onglet que son robots.txt interdit (`/*?pid`): seuls code, nom, marque, photo et rayon sont pris.

Mise a jour automatique: `nightly.sh` sur le M2 (tache `com.theo.world-products`, toutes les 8 heures). Journal: `~/worldshops/nightly.log`.

Trous: `build.py` fait preter la composition d'un meme produit vendu ailleurs (`twins`), puis `fill.py` cherche le reste sur le web avec Serper
(essai du 28 dec.: 912 produits portugais remplis sur 2 479, 4 354 credits). Il ne tourne la nuit que si `fill.keys` nomme des cles.
Controle de la lecture: `python3 test_parse.py`.
