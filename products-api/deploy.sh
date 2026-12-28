#!/bin/bash
# Met le serveur en ligne: tests, publication, secrets, controle. Aucune cle n'est affichee.
set -euo pipefail
cd "$(dirname "$0")"
C=/Users/Shared/Claude/.credentials
node --test test.mjs >/dev/null || { echo "Tests en echec, rien n'est publie."; exit 1; }
val() { sed -nE "s/^(export )?$2=[\"']?([^\"']*)[\"']?$/\2/p" "$C/$1" | head -1; }
export CLOUDFLARE_EMAIL="$(val cloudflare-hosting.env CF_HOST_EMAIL_2)" CLOUDFLARE_API_KEY="$(val cloudflare-hosting.env CF_HOST_TOKEN_2)" CLOUDFLARE_ACCOUNT_ID="$(val cloudflare-hosting.env CF_HOST_ACCOUNT_2)"
npx --yes wrangler@4 deploy 2>&1 | grep -Ei "deployed|https://|error|version id" || true
names="$(npx --yes wrangler@4 secret list 2>/dev/null || echo '[]')"
grep -q '"SERPER_API_KEY"' <<<"$names" && [ "${1:-}" != "--key" ] || val serper.env "${SERPER_NAME:-SERPER_API_KEY_39}" | tr -d '\n' | npx --yes wrangler@4 secret put SERPER_API_KEY >/dev/null
# Le sel ne se change pas a chaque envoi: il ne sert qu'a rendre les adresses IP illisibles.
grep -q '"IP_SALT"' <<<"$names" || openssl rand -hex 24 | tr -d '\n' | npx --yes wrangler@4 secret put IP_SALT >/dev/null
sleep 5
curl -s https://lifeos-products.rsvhost2.workers.dev/health; echo
# Le M2 republie le catalogue deux fois par jour (tools/worldshops/nightly.sh): il lui faut le meme code.
[ "$(whoami)" = m2 ] || rsync -a --exclude catalog --exclude .wrangler ./ macmini-m2:worldshops/products-api/ || echo "Copie vers le M2 en echec: relancer deploy.sh avant ce soir."
