import Foundation

/// Serveur de recherche web de Yuko (`products-api/`): un code absent de toutes les bases, ou une
/// fiche vide. Il cherche le produit sur le web, verifie chaque valeur sur la page, et garde la
/// reponse pour tout le monde. L'app n'envoie que le code-barres: ni compte, ni identifiant.
/// Il regarde d'abord le catalogue des magasins (gratuit), puis cherche sur le web.
/// Reserve a un produit OUVERT ou SCANNE, jamais aux lignes d'une liste: chaque nouveau produit
/// coute une recherche payee, limitee par jour.
enum ProductServer {
    static let host = "https://lifeos-products.rsvhost2.workers.dev"

    struct Reply: Decodable, Equatable {
        struct Values: Decodable, Equatable {
            let kcal, fat, saturatedFat, carbohydrates, sugars, salt, proteins, fiber: Double?
        }
        let status: String
        let name, brand, kind, category, ingredients, source: String?
        let nutriments: Values?
        /// Fiche venue du catalogue des magasins (`ShopCatalog`).
        var image, country, from: String?
        /// Principes actifs et doses ecrits sur l'etiquette ("Creatine Monohydrate 5 g").
        var actives: [String]?
        /// Vitamines et mineraux par portion, en grammes.
        var micros: [String: Double]?

        var page: String? { source.flatMap(URL.init)?.host.map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 } }
        var values: CatalogProduct.Nutriments? {
            nutriments.map { .init(energyKcal: $0.kcal, proteins: $0.proteins, carbohydrates: $0.carbohydrates, sugars: $0.sugars, fat: $0.fat, saturatedFat: $0.saturatedFat, fiber: $0.fiber, salt: $0.salt) }
                .flatMap { $0 == .init() || !LabelText.coherent($0) ? nil : $0 }
        }
        var reading: PackageReading {
            .init(name: name, brand: brand, kind: kind.flatMap(PackageReading.Kind.init), ingredients: ingredients, nutriments: values, engine: page.map { "une page web (\($0))" } ?? "une recherche web")
        }
        /// Jouet, lampe: rien a noter.
        var isObject: Bool { kind == "other" }
    }

    enum Outcome: Equatable { case found(Reply), nothing, unavailable(String) }

    /// Session a part: celle du catalogue coupe apres 12 secondes, meme quand la requete en
    /// demande plus, et la premiere recherche d'un produit en prend 10 a 40.
    nonisolated(unsafe) static var session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 60
        return URLSession(configuration: c)
    }()

    static func find(_ barcode: String) async -> Outcome {
        guard let code = Barcode.normalize(barcode), code.checksumValid == true, let url = URL(string: "\(host)/v1/product/\(code.canonical)") else { return .nothing }
        var answer = try? await session.data(from: url)
        // Coupure en route: le serveur a continue et garde la reponse, elle arrive tout de suite.
        if answer == nil, !Task.isCancelled { answer = try? await session.data(from: url) }
        guard let (data, r) = answer else { return .unavailable("Recherche web impossible : vérifie ta connexion.") }
        switch (r as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200: break
        case 400: return .nothing
        case 429, 503: return .unavailable("La recherche web a atteint sa limite du jour. Photographie l'emballage.")
        case let s: return .unavailable("Recherche web impossible (erreur \(s)).")
        }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else { return .unavailable("Réponse illisible de la recherche web.") }
        return reply.name == nil ? .nothing : .found(reply)
    }

    /// Ce que la page ajoute a une fiche deja connue, si ca lui donne une meilleure note.
    static func label(for p: CatalogProduct, from r: Reply) -> AutoLabel? {
        guard r.ingredients != nil || r.values != nil else { return nil }
        return .init(barcode: p.barcode, ingredientsText: p.ingredientsText == nil ? r.ingredients : nil, nutriments: r.values, readAt: Date(), origin: r.reading.engine)
    }
}
