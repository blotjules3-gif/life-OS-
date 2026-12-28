import Foundation

/// Produit absent de TOUTES les bases: Gemini le cherche sur le web (Google Search) avec la cle
/// de l'utilisateur, puis l'app ouvre la page citee et verifie elle-meme. Une valeur qui n'est
/// pas ecrite sur cette page est jetee: un modele qui ne trouve pas invente volontiers.
enum WebProductSearch {
    static let model = "gemini-3.8-flash"

    static func prompt(_ code: String) -> String {
        """
        Search the web for the product whose barcode (EAN, JAN, UPC) is exactly \(code). Try the number alone, then the product name with "ingredients" and "nutrition" in the language of its country.
        Answer ONLY with JSON:
        {"name":"","brand":"","kind":"food|drink|supplement|cosmetic|household|pet|medicine","ingredients":"","kcal":null,"fat":null,"saturatedFat":null,"carbohydrates":null,"sugars":null,"salt":null,"proteins":null,"fiber":null,"sodium_mg":null,"basis":100,"source":""}
        - Copy only what a page says about THIS product. Never guess: unknown stays null or empty.
        - Numbers per 100 g or 100 ml with basis 100. If the page only gives a serving, copy its numbers and put the serving weight in grams in basis.
        - source: full address of the page that has the ingredients or the nutrition values.
        """
    }

    enum Outcome: Equatable {
        /// `page`: site qui donne ces donnees, affiche a l'ecran.
        case found(PackageReading, page: String)
        case nothing
        case unavailable(String)
    }

    private struct Answer: Decodable {
        struct Candidate: Decodable { struct Content: Decodable { struct Part: Decodable { let text: String? }; let parts: [Part]? }; let content: Content? }
        let candidates: [Candidate]?
    }

    static func find(barcode: String, key: String) async -> Outcome {
        var r = URLRequest(url: URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent")!, timeoutInterval: 45)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // Dans un en-tete, pas dans l'adresse: une adresse finit dans les journaux.
        r.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        r.httpBody = try? JSONSerialization.data(withJSONObject: ["contents": [["parts": [["text": prompt(barcode)]]]], "tools": [["google_search": [String: String]()]], "generationConfig": ["temperature": 0]])
        guard let (data, resp) = try? await ProductCatalog.session.data(for: r) else { return .unavailable("Recherche web impossible : pas de réseau.") }
        switch (resp as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200: break
        case 429: return .unavailable("Ta clé Gemini a atteint sa limite du jour. Photographie l'emballage.")
        case 401, 403, 400: return .unavailable("Ta clé Gemini est refusée. Vérifie-la dans les réglages de ton coach.")
        case let s: return .unavailable("Recherche web impossible (erreur \(s)).")
        }
        let text = (try? JSONDecoder().decode(Answer.self, from: data))?.candidates?.first?.content?.parts?.compactMap(\.text).joined() ?? ""
        guard let said = PackageReader.parse(text, engine: "Gemini"), let address = source(text), let page = await read(address) else { return .nothing }
        return verified(said, page: page, host: address.host ?? "").map { .found($0, page: address.host ?? "") } ?? .nothing
    }

    static func source(_ text: String) -> URL? {
        guard let a = text.firstIndex(of: "{"), let b = text.lastIndex(of: "}"), a < b,
              let o = try? JSONSerialization.jsonObject(with: Data(text[a...b].utf8)) as? [String: Any],
              let s = o["source"] as? String, let u = URL(string: s), u.scheme == "https", let h = u.host, h.contains("."), !h.hasSuffix(".local") else { return nil }
        return u
    }

    private static func read(_ url: URL) async -> String? {
        guard let (d, r) = try? await ProductCatalog.session.data(for: URLRequest(url: url, timeoutInterval: 12)), (r as? HTTPURLResponse)?.statusCode == 200, d.count < 6_000_000 else { return nil }
        return MedicinePage.plain(String(decoding: d, as: UTF8.self)[...])
    }

    /// Garde ce qui est ecrit sur la page, par les memes controles qu'une photo d'emballage.
    static func verified(_ said: PackageReading, page: String, host: String) -> PackageReading? {
        // La page doit parler de ce produit.
        guard let name = said.name, PackageReader.written(name, in: page, share: 0.6) else { return nil }
        let r = PackageReader.checked(said, in: page)
        return r.ingredients == nil && r.nutriments == nil && r.kind == nil ? nil : r
    }
}
