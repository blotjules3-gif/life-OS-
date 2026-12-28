#!/bin/bash
# M2, toutes les 8 heures (com.theo.world-products; le reglage par heure fixe ne partait pas): relance la lecture des magasins, refait le catalogue, le met en ligne.
# Rien n'est publie si le nouveau catalogue est plus petit que celui en ligne, ou s'il manque de la place.
export PATH="$HOME/.local/node/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
export PYTHONUTF8=1 LANG=en_US.UTF-8
cd ~/worldshops || exit 1
say() { echo "$(date '+%d/%m %H:%M') $*" >> nightly.log; }
bash run-m2.sh >/dev/null 2>&1
# La copie deja en ligne ne sert plus ici: elle prend 0,8 Go sur un disque presque plein.
rm -rf new products-api/catalog; mkdir new
for k in 1 2 3 4 5 6; do free=$(df -m / | awk 'END{print $4}'); [ "$free" -gt 2500 ] && break; sleep 600; done
[ "$free" -gt 2500 ] || { say "ARRET: $free Mo libres, il en faut 2 500"; exit 1; }
# Trous cherches sur d'autres sites, avec les cles Serper nommees dans fill.keys ("SERPER_API_KEY_42,SERPER_API_KEY_43"). Vide: rien n'est depense.
[ -s fill.keys ] && [ -s holes.jsonl ] && nice -n 15 python3 fill.py holes.jsonl filled.jsonl.gz --once --max 1200 --keys "$(tr -d '[:space:]' < fill.keys)" >> fill.log 2>&1
nice -n 15 python3 build.py new --procs 4 --cache cache --filled filled.jsonl.gz --holes holes.jsonl --raw raw --raw rawmb --official official/usda.jsonl.gz --official official/dsld.jsonl.gz --meds official/medicines.jsonl.gz > build.log 2>&1 || { say "ARRET: construction en echec: $(tail -1 build.log | cut -c1-200)"; exit 1; }
old=$(curl -s -m 20 https://lifeos-products.rsvhost2.workers.dev/health | sed -nE 's/.*"catalog":([0-9]+).*/\1/p'); n=$(python3 -c 'import json;print(json.load(open("new/about.json"))["total"])')
[ -n "$old" ] && [ "$n" -ge $((old * 97 / 100)) ] || { say "ARRET: $n produits contre ${old:-?} en ligne"; exit 1; }
mv new products-api/catalog
products-api/deploy.sh > deploy.log 2>&1; sleep 20
live=$(curl -s -m 20 https://lifeos-products.rsvhost2.workers.dev/health | sed -nE 's/.*"catalog":([0-9]+).*/\1/p')
[ "$live" = "$n" ] && say "EN LIGNE: $n produits (avant: $old)" || say "ECHEC de la mise en ligne: $(grep -iE 'error' deploy.log | head -1 | cut -c1-200)"
