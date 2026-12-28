import Foundation

// MARK: - Catalogue des magasins et des bases officielles
//
// Demande de Theo (28 dec. 2026): "va sur les supermarchés de chaque pays, prends tous les
// produits". Une creatine sur deux vendue au Portugal n'etait dans aucune base ouverte, alors que
// le site du supermarche donne son code, sa photo sur fond blanc et ses ingredients.
//
// Le catalogue est fait par `tools/worldshops/` (magasins qui acceptent les robots, USDA, NIH,
// registres de medicaments) et servi par notre serveur (`products-api/`). L'app n'envoie que le
// code-barres, un nom, ou une photo que l'utilisateur vient de prendre pour la reconnaitre.
// Une panne ici ne bloque jamais un scan.

enum ShopCatalog {
    /// Pays couverts par le catalogue en ligne, mis a jour a chaque nouvelle recolte (`about.json`).
    static let countries = 45

    struct Hit: Decodable, Equatable, Identifiable {
        let code: String
        let name: String
        let brand: String?
        let kind: String?
        /// Ressemblance avec le nom cherche, de 0 a 1.
        let match: Double
        var id: String { code }
    }

    struct Seen: Decodable, Equatable {
        enum Kind: String, Decodable { case packaged, fresh, dish, other }
        let type: Kind
        let name, brand, name_fr, name_en, kind: String?
        let confidence: Double
        let products: [Hit]
    }

    enum Failure: Error, Equatable {
        case limit, offline, unreadable
        var message: String {
            switch self {
            case .limit: "La reconnaissance de photos a atteint sa limite du jour. Scanne le code-barres ou cherche le nom."
            case .offline: "Reconnaissance impossible : vérifie ta connexion."
            case .unreadable: "Photo illisible. Reprends-la de plus près, bien éclairée."
            }
        }
    }

    private struct Results: Decodable { let products: [Hit] }

    private static func get(_ path: String, _ query: [URLQueryItem] = [], timeout: TimeInterval = 8) async -> Data? {
        var c = URLComponents(string: ProductServer.host + path)!
        if !query.isEmpty { c.queryItems = query }
        guard let url = c.url, let (data, r) = try? await ProductCatalog.session.data(for: URLRequest(url: url, timeoutInterval: timeout)),
              (r as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }

    /// La fiche d'un magasin pour ce code. Jamais de recherche payee. Nil: absent ou en panne.
    static func product(_ code: String) async -> CatalogProduct? {
        guard let data = await get("/v1/catalog/\(code)"), let r = try? JSONDecoder().decode(ProductServer.Reply.self, from: data) else { return nil }
        return product(from: r, code: code)
    }

    /// Nil: pas de reponse. Une panne n'est pas « aucun produit ».
    static func search(_ text: String) async -> [Hit]? {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count >= 2 else { return [] }
        guard let data = await get("/v1/search", [.init(name: "q", value: String(q.prefix(200)))]) else { return nil }
        return (try? JSONDecoder().decode(Results.self, from: data))?.products
    }

    /// Reconnait un produit ou un aliment brut. La photo est lue par le serveur puis oubliee.
    static func identify(jpeg: Data, text: String) async -> Result<Seen, Failure> {
        var c = URLComponents(string: ProductServer.host + "/v1/identify")!
        if !text.isEmpty { c.queryItems = [.init(name: "text", value: String(text.prefix(500)))] }
        var r = URLRequest(url: c.url!, timeoutInterval: 40)
        r.httpMethod = "POST"; r.httpBody = jpeg
        r.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        guard let (data, response) = try? await ProductServer.session.data(for: r) else { return .failure(.offline) }
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200: return (try? JSONDecoder().decode(Seen.self, from: data)).map(Result.success) ?? .failure(.unreadable)
        case 429: return .failure(.limit)
        case 413, 415, 422: return .failure(.unreadable)
        default: return .failure(.offline)
        }
    }

    // MARK: Reponse du serveur -> fiche

    static func countryTag(_ code: String?) -> String? {
        code.flatMap { Locale(identifier: "en_US").localizedString(forRegionCode: $0) }.map { "en:" + PetLabel.fold($0).replacingOccurrences(of: " ", with: "-") }
    }

    static func product(from r: ProductServer.Reply, code: String) -> CatalogProduct? {
        guard let name = PackageReader.clean(r.name) else { return nil }
        let kind = r.kind.flatMap(PackageReading.Kind.init) ?? .food
        let source: CatalogProduct.Source = switch kind {
        case .cosmetic: .beauty; case .household: .product; case .pet: .pet; case .medicine: .medicine; default: .food
        }
        var p = CatalogProduct(barcode: code, source: source, name: name)
        p.brand = PackageReader.clean(r.brand)
        p.categories = kind == .supplement || kind == .drink ? kind.tags : []
        p.genericName = r.category
        p.countries = [countryTag(r.country)].compactMap { $0 }
        p.imageURL = r.image.flatMap(URL.init); p.imageSmallURL = p.imageURL
        let site = r.from.map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 } ?? r.page
        p.origin = site
        p.micros = r.micros
        p.actives = r.actives
        if let list = r.ingredients { p.setPhotographedIngredients(list) }
        switch kind {
        case .medicine:
            let parts = (r.category ?? "").components(separatedBy: " · ")
            p.medicine = MedicineFacts(cis: "db:\(site ?? "registre officiel")|\(r.source ?? "")", form: (parts.first ?? "").lowercased(),
                                       routes: WorldMedicines.routes(parts.dropFirst().map { $0 }), actives: r.actives ?? [], homeopathic: false)
        case .pet:
            // Sur les sites des magasins, les constituants sont ecrits a la suite de la composition.
            let text = [r.ingredients, r.actives?.joined(separator: "\n")].compactMap { $0 }.joined(separator: "\n")
            let a = PetLabel.analytics(text)
            if !a.isEmpty {
                p.petAnalysis = .init(protein: a.protein, fat: a.fat, fibre: a.fibre, ash: a.ash, moisture: a.moisture, taurine: a.taurine, calcium: a.calcium, phosphorus: a.phosphorus)
            }
            p.actives = nil
        default:
            p.nutriments = r.values ?? .init()
        }
        return p
    }

    /// Une fiche d'une base ouverte, completee par celle du magasin: ce qui manque, et une photo
    /// propre a la place de celle d'un contributeur. Rien de connu n'est remplace.
    static func merged(_ p: CatalogProduct, with shop: CatalogProduct?) -> CatalogProduct {
        guard let shop, p.source != .local, !p.isTobacco else { return p }
        // Une base de codes ramasses sur le web ne donne souvent qu'un nom: le magasin passe devant.
        if p.origin == OpenBarcodes.name || p.isNameless && p.ingredientsText == nil && p.nutriments == .init() { return shop }
        guard p.source != .medicine else {
            var q = p
            if q.imageURL == nil { q.imageURL = shop.imageURL; q.imageSmallURL = shop.imageURL }
            return q
        }
        var q = p, took = false
        let same = p.isCosmetic == shop.isCosmetic && p.isPetFood == shop.isPetFood && !shop.isMedicine
        if p.isNameless { q.name = shop.name; q.brand = p.brand ?? shop.brand }
        if same {
            if p.ingredientsText == nil, let list = shop.ingredientsText { q.setPhotographedIngredients(list); took = true }
            if !p.isCosmetic, !p.isPetFood {
                let filled = p.nutriments.filled(with: shop.nutriments)
                // Deux tableaux qui se contredisent: celui de la base reste.
                if filled != p.nutriments, LabelText.coherent(filled) { q.nutriments = filled; took = true }
            }
            if p.petAnalysis == nil, let a = shop.petAnalysis { q.petAnalysis = a; took = true }
            q.micros = p.micros ?? shop.micros; q.actives = p.actives ?? shop.actives
        }
        if let photo = shop.imageURL, p.imageURL == nil || p.imageFromProducer != true { q.imageURL = photo; q.imageSmallURL = photo; q.imageFromProducer = nil }
        if took { q.autoRead = true; q.filledFrom = shop.origin ?? "le site d'un magasin" }
        return q
    }
}
