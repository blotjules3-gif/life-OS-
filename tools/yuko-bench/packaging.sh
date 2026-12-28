#!/bin/bash
# Lit les photos d'emballage de vrais produits comme s'ils etaient inconnus, avec le code de
# l'app, et compare a la fiche. Avec Apple Intelligence si ce Mac l'a.
#   tools/yuko-bench/packaging.sh 20 produits.json [-v]
# produits.json: [{"code":"...","photos":["https://...face","...ingredients","...valeurs"]}]
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
KEEP="$work" BUILD_ONLY=1 "$here/search.sh"
cp "$here/packaging/main.swift" "$work/main.swift"
(cd "$work" && swiftc -swift-version 5 -enable-bare-slash-regex ./*.swift -o pack 2>&1 | grep "error:" || true)
"$work/pack" "$@"
