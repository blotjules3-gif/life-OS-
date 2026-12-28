import Foundation

// MARK: - Un produit absent d'Open Food Facts existe presque toujours ailleurs sur le web
//
// Demande de Theo (27 dec. 2026): "there's no way I find a product that has no rating".
// Deux moyens, sans cle ni compte:
//   1. barcode.tn3w.dev: 138 millions de codes reunis depuis des bases ouvertes et les pages
//      des magasins (Common Crawl, USDA, Nudger, registres officiels). Licence ODbL.
//   2. le meme produit sous un AUTRE code: "Nocciolata Bianca 250 g" n'est pas connue, mais
//      "Nocciolata Bianca 350 g" l'est, avec ses ingredients et ses valeurs.
// Source d'appoint seulement: une panne ici ne doit jamais bloquer un scan.

enum OpenBarcodes {
    static let name = "barcode.tn3w.dev"
    private static let host = "https://barcode.tn3w.dev"

    struct Item: Decodable {
        struct Derived: Decodable { struct Category: Decodable { let id: String? }; let category: Category? }
        let gtin: String?
        let name: String?
        let generic_name: String?
        let brand: String?
        let quantity: String?
        let category_id: String?
        let image_url: String?
        let ingredients: String?
        let additives: [String]?
        let allergens: [String]?
        let nutri_score: String?
        let nutri_score_points: Double?
        let nova_group: Double?
        let energy_kilocalories_per_100_grams: Double?
        let fat_grams_per_100_grams: Double?
        let saturated_fat_grams_per_100_grams: Double?
        let carbohydrates_grams_per_100_grams: Double?
        let sugars_grams_per_100_grams: Double?
        let fiber_grams_per_100_grams: Double?
        let proteins_grams_per_100_grams: Double?
        let salt_grams_per_100_grams: Double?
        let derived: Derived?
    }
    private struct Page: Decodable { let products: [Item] }

    enum Lookup: Equatable { case found(CatalogProduct), absent, unavailable }

    static func lookup(_ code: String) async -> Lookup {
        guard let url = URL(string: "\(host)/api/gtin/\(code)"),
              let (data, r) = try? await ProductCatalog.session.data(for: URLRequest(url: url, timeoutInterval: 8)) else { return .unavailable }
        let status = (r as? HTTPURLResponse)?.statusCode ?? 0
        // 400: code interne d'un magasin, sans chiffre de controle valable.
        if status == 404 || status == 400 { return .absent }
        guard status == 200, let item = try? JSONDecoder().decode(Item.self, from: data) else { return .unavailable }
        return product(item, code: code).map(Lookup.found) ?? .absent
    }

    static func search(_ query: String) async -> [CatalogProduct] {
        var c = URLComponents(string: "\(host)/api/search")!
        c.queryItems = [.init(name: "q", value: query)]
        guard let url = c.url, let (data, r) = try? await ProductCatalog.session.data(for: URLRequest(url: url, timeoutInterval: 8)),
              (r as? HTTPURLResponse)?.statusCode == 200, let page = try? JSONDecoder().decode(Page.self, from: data) else { return [] }
        return page.products.compactMap { i in i.gtin.flatMap { product(i, code: $0) } }
    }

    static func product(_ i: Item, code: String) -> CatalogProduct? {
        guard let name = (i.name ?? i.generic_name)?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
        let (source, tags) = shelf(i.derived?.category?.id, name: name)
        var p = CatalogProduct(barcode: code, source: source, name: name)
        p.brand = i.brand; p.quantity = i.quantity
        p.categories = tags + (i.category_id.map { [$0] } ?? [])
        p.ingredientsText = i.ingredients
        p.additives = (i.additives ?? []).map { "en:" + $0.lowercased().replacingOccurrences(of: "en:", with: "") }
        if p.additives.isEmpty, let t = i.ingredients { p.additives = ProductScore.additives(inText: t) }
        p.allergens = i.allergens ?? []
        p.nutriments = .init(energyKcal: i.energy_kilocalories_per_100_grams, proteins: i.proteins_grams_per_100_grams, carbohydrates: i.carbohydrates_grams_per_100_grams,
                             sugars: i.sugars_grams_per_100_grams, fat: i.fat_grams_per_100_grams, saturatedFat: i.saturated_fat_grams_per_100_grams,
                             fiber: i.fiber_grams_per_100_grams, salt: i.salt_grams_per_100_grams)
        if let g = i.nutri_score, let n = i.nutri_score_points { p.nutriscoreGrade = g; p.nutriscoreScore = Int(n) }
        p.novaGroup = i.nova_group.map { Int($0) }
        p.imageURL = i.image_url.flatMap(URL.init); p.imageSmallURL = p.imageURL
        p.origin = "\(Self.name) (bases ouvertes et pages de magasins, licence ODbL)"
        return p
    }

    /// Rayon (taxonomie Shopify) -> base et etiquettes que la note connait.
    private static let shelves: [(id: String, source: CatalogProduct.Source, tags: [String])] = [
        ("fb-1-1", .food, ["en:beverages", "en:alcoholic-beverages"]), ("fb-1-3", .food, ["en:beverages", "en:coffees"]), ("fb-1-7", .food, ["en:beverages", "en:fruit-juices"]),
        ("fb-1-9", .food, ["en:beverages", "en:milks"]), ("fb-1-12", .food, ["en:beverages", "en:sodas"]), ("fb-1-14", .food, ["en:beverages", "en:teas"]),
        ("fb-1-16", .food, ["en:beverages", "en:waters"]), ("fb-1", .food, ["en:beverages"]),
        ("fb-2-1", .food, ["en:biscuits-and-cakes"]), ("fb-2-3", .food, ["en:confectioneries"]), ("fb-2-4", .food, ["en:sauces"]), ("fb-2-6", .food, ["en:dairies"]),
        ("fb-2-7", .food, ["en:spreads"]), ("fb-2-9", .food, ["en:ice-creams-and-sorbets"]), ("fb-2-10", .food, ["en:fruits-and-vegetables-based-foods"]),
        ("fb-2-11", .food, ["en:cereals-and-their-products"]), ("fb-2-12", .food, ["en:meats-and-their-products"]), ("fb-2-13", .food, ["en:nuts"]), ("fb-2-14", .food, ["en:pastas"]),
        ("fb-2-15", .food, ["en:meals"]), ("fb-2-16", .food, ["en:condiments"]), ("fb-2-17", .food, ["en:salty-snacks"]), ("fb-2-18", .food, ["en:soups"]),
        ("fb-2-19", .food, ["en:meat-alternatives"]), ("fb-3", .product, ["en:cigarettes"]), ("fb", .food, []),
        ("hb-1-9", .food, ["en:dietary-supplements"]), ("hb-3-8", .product, [CatalogProduct.objectTag]), ("hb-3", .beauty, []), ("hb-1", .product, [CatalogProduct.objectTag]), ("hb", .beauty, []),
        ("hg-10-6", .product, [CatalogProduct.localHouseholdTag]), ("bt-1", .beauty, []), ("bt-10", .food, []),
        ("ap-2-2", .pet, ["en:cat-food"]), ("ap-2-3", .pet, ["en:dog-food"]),
    ]

    /// Mots qui decident quand le rayon manque: ce qui se met sur la peau, puis ce qui nettoie.
    private static let beautyWords = ["shampoo", "shampooing", "shampoing", "champu", "shower gel", "gel douche", "gel de ducha", "duschgel", "deodorant", "desodorante", "toothpaste", "dentifrice", "zahnpasta",
                                      "creme visage", "face cream", "body lotion", "parfum", "eau de toilette", "mascara", "lipstick", "шампунь", "гель для душа", "крем для", "зубная паста", "дезодорант", "мыло"]
    private static let cleaningWords = ["detergent", "lessive", "laundry", "jabon liquido para ropa", "suavizante", "adoucissant", "weichspuler", "waschmittel", "dishwasher", "lave vaisselle", "liquide vaisselle",
                                        "lavavajillas", "bleach", "javel", "lejia", "cleaner", "nettoyant", "limpiador", "reiniger", "порошок стиральн", "для стирки", "чистящ"]
    private static let objectWords = ["led lamp", "led lys", "leuchtstoff", "light bulb", "ampoule led", "batteries", "piles alcalines", "t-shirt", "starter osram", "usb", "charger"]

    static func shelf(_ id: String?, name: String) -> (CatalogProduct.Source, [String]) {
        if let id {
            // Le plus long prefixe: "fb-1-14-2" est du the avant d'etre une boisson.
            if let s = shelves.filter({ id == $0.id || id.hasPrefix($0.id + "-") }).max(by: { $0.id.count < $1.id.count }) { return (s.source, s.tags) }
            return (.product, [CatalogProduct.objectTag])
        }
        let n = PetLabel.fold(name)
        if objectWords.contains(where: { n.contains(PetLabel.fold($0)) }) { return (.product, [CatalogProduct.objectTag]) }
        if cleaningWords.contains(where: { n.contains(PetLabel.fold($0)) }) { return (.product, [CatalogProduct.localHouseholdTag]) }
        if beautyWords.contains(where: { n.contains(PetLabel.fold($0)) }) { return (.beauty, []) }
        return (.food, [])
    }

    // MARK: Le meme produit sous un autre code

    /// Mots qui identifient le produit: sans la marque a part, sans poids ni emballage.
    static func identity(_ name: String, _ brand: String?) -> Set<String> {
        let skip: Set<String> = ["the", "and", "with", "les", "des", "aux", "avec", "pour", "sans", "bio", "organic", "pack", "pcs", "pieces", "piece", "bouteille", "bottle", "boite", "sachet", "lot", "gr", "grs", "kg", "ml", "cl",
                                 "bot", "для", "без", "мягуп", "россия", "new", "por", "con", "mit", "und", "der", "die", "das", "von"]
        let all = PetLabel.fold((brand.map { $0 + " " } ?? "") + name).split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        return Set(all.filter { w in w.count >= 3 && !skip.contains(w) && w.rangeOfCharacter(from: .decimalDigits) == nil }.map { $0.count > 4 && $0.hasSuffix("s") ? String($0.dropLast()) : $0 })
    }

    /// Le candidat dont le nom dit la MEME chose dans les deux sens, avec des donnees completes.
    /// "Yaourt nature" ne suffit pas: il faut au moins trois mots, dont la marque.
    static func twin(of p: CatalogProduct, among list: [CatalogProduct]) -> CatalogProduct? {
        let mine = identity(p.name, p.brand)
        guard mine.count >= 3 else { return nil }
        let brand = p.brand.map { identity($0, nil) } ?? []
        let scored = list.compactMap { c -> (CatalogProduct, Double)? in
            guard c.barcode != p.barcode, c.isCosmetic == p.isCosmetic, c.isPetFood == p.isPetFood else { return nil }
            let theirs = identity(c.name, c.brand)
            // Le NOM doit concorder, pas seulement la marque ("Coca-Cola 1 L" n'est pas l'eau "Ciel"
            // de The Coca-Cola Company).
            let a = identity(p.name, nil), b = identity(c.name, nil)
            guard !a.isEmpty, !b.isEmpty, Double(a.intersection(b).count) >= 0.6 * Double(min(a.count, b.count)), !a.isDisjoint(with: b) else { return nil }
            guard !theirs.isEmpty, brand.isEmpty || !brand.isDisjoint(with: theirs) else { return nil }
            let r = ProductScore.evaluate(c)
            guard r.value != nil, !r.provisional else { return nil }
            let same = Double(mine.intersection(theirs).count)
            guard same / Double(mine.count) >= 0.75, same / Double(theirs.count) >= 0.75 else { return nil }
            return (c, same / Double(mine.union(theirs).count))
        }
        return scored.max { $0.1 < $1.1 }?.0
    }

    static func findTwin(of p: CatalogProduct) async -> CatalogProduct? {
        guard !p.isNameless, !p.isMedicine, identity(p.name, p.brand).count >= 3 else { return nil }
        let q = ((p.brand.map { $0 + " " } ?? "") + p.name)
        if p.isCosmetic {
            if let t = twin(of: p, among: CosmeticIndex.current.search(identity(p.name, p.brand).prefix(4).joined(separator: " "), limit: 40)) { return t }
            return twin(of: p, among: await search(q))
        }
        async let a = ProductCatalog.similar(query: q, category: nil, source: .food)
        async let b = search(q)
        return twin(of: p, among: (await a ?? []) + (await b))
    }
}
