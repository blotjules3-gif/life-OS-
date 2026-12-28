#!/bin/bash
# Compte les produits notes dans les premiers resultats de recherche, avec le vrai code
# Swift de l'app et les bases en direct (environ une minute). Lit aussi les photos
# d'etiquettes et fait les estimations, comme l'app.
#   tools/yuko-bench/search.sh                    # les 8 recherches de reference
#   tools/yuko-bench/search.sh "nutella,skyr"
#   tools/yuko-bench/search.sh --codes 5607780042500,5601607080010   # un scan, avec le detail de la note
#   tools/yuko-bench/search.sh --catalog products-api/catalog 60      # notes du catalogue des magasins, par type
#   tools/yuko-bench/search.sh --medicines 300    # note mediane des medicaments, par forme
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
app="$here/../../LifeOS"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cp "$app"/Services/{ProductCatalog,ProductScore,PetFoodScore,PetLabel,Barcode,CosmeticINCI,ProductStore,AppLogger,ProductCompletion,ProductFit,AmountInput,MedicineCatalog,MedicineScore,PackageReader,CosmeticIndex,WorldLabels,WorldMedicines,GenericFoods,WorldFood,OpenBarcodes,ProductServer,ShopCatalog,SupplementScore,OtherAnimalScore,RawProduce}.swift \
   "$app/Core/AppPaths.swift" "$app"/Resources/{cosing_*,bdpm_*,cosmetics.sqlite,ciqual_*,worldfood*} "$here/search/main.swift" "$work/"
# PetEnrichment importe UIKit: seuls ses deux types de donnees servent ici.
{ echo "import Foundation"; sed -n '/^struct PetProfile/,/^}/p;/^enum PetMerge/,/^}/p' "$app/Services/PetEnrichment.swift"; } > "$work/PetTypes.swift"
cat > "$work/Stub.swift" <<'SWIFT'
enum SentryConfig { static func capture(error: Error, context: String) {} }
func frNumber(_ v: Double) -> String { ProductScore.fmt(v) }
SWIFT
if [ -n "${BUILD_ONLY:-}" ]; then rm "$work/main.swift"; cp -R "$work/." "$KEEP/"; exit 0; fi
(cd "$work" && swiftc -swift-version 5 -enable-bare-slash-regex ./*.swift -o bench 2>&1 | grep "error:" || true)
[ -n "${KEEP:-}" ] && cp -R "$work/." "$KEEP/"
"$work/bench" "${@:-yaourt,jambon,biscuit,coca,pates,fromage,shampoing,chips}"
