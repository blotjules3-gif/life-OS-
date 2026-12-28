# Serveur Yuko : chercher un produit sur le web

`GET /v1/product/<code-barres>` : nom, marque, ingredients et valeurs pour 100 g, avec la page d'origine.
`GET /health` : recherches du jour et limite.

1. Le nom : barcode.tn3w.dev, Open Food Facts, sinon une recherche Google du code (Serper, 1 credit).
2. Les pages qui citent ce code, puis une deuxieme recherche « nom + ingredients » dans la langue du pays (1 credit).
3. Une IA (Workers AI) lit la page. **Chaque valeur est verifiee sur la page** : ce qui n'y est pas ecrit est jete.
4. La reponse est gardee (180 jours complete, 30 partielle, 14 rien) : le produit suivant ne coute plus rien.

Garde-fous : 60 recherches par jour pour tout le monde (`DAILY_SEARCHES`), 30 produits nouveaux par personne et par jour
(`IP_DAILY`), robots.txt respecte, un site qui refuse les robots d'IA n'est pas lu, aucune adresse IP gardee
(seulement une empreinte du jour, effacee le lendemain).

Reponses : `found` (tout y est), `partial` (nom, parfois ingredients ou une partie des valeurs), `nothing`, `unavailable` (503, quota).

    node --test test.mjs          # sans reseau
    ./deploy.sh                   # tests, secrets, mise en ligne, controle

Compte Cloudflare 2 (`rsvhost2`), cle Serper `SERPER_API_KEY_39` de `.credentials/serper.env`.
Changer une limite : `wrangler.toml`, puis `./deploy.sh`.
