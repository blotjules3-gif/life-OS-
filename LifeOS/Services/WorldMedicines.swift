import Foundation

// MARK: - Medicaments hors de France
//
// Deux bases officielles donnent les excipients, sans cle: CIMA (Espagne, AEMPS) et openFDA
// (Etats-Unis, FDA). Meme methode de note que pour la France. Ailleurs: photo de la notice.

enum WorldMedicines {

    /// Boite espagnole: 847000 + code national (6 chiffres) + controle.
    static func spanishCode(_ barcode: String) -> String? {
        guard barcode.count == 13, barcode.hasPrefix("847000") else { return nil }
        return String(barcode.dropFirst(6).prefix(6))
    }

    /// Boite americaine: UPC "3" + NDC sur 10 chiffres + controle.
    static func americanNDC(_ barcode: String) -> String? {
        guard barcode.count == 13, barcode.hasPrefix("03") else { return nil }
        return String(barcode.dropFirst(2).prefix(10))
    }

    /// Nil: ce code n'est pas un medicament connu ici, ou la base ne repond pas.
    static func lookup(_ barcode: String) async -> CatalogProduct? {
        if let cn = spanishCode(barcode) { return await spain(cn, barcode) }
        if let ndc = americanNDC(barcode) { return await america(ndc, barcode) }
        return nil
    }

    private static func get(_ url: URL?) async -> Data? {
        guard let url, let (data, r) = try? await ProductCatalog.session.data(for: URLRequest(url: url, timeoutInterval: 12)),
              (r as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }

    /// "VÍA ORAL", "TOPICAL" -> les mots de la base francaise, que la methode connait.
    static func routes(_ raw: [String]) -> [String] {
        raw.map { r in
            let f = PetLabel.fold(r)
            if f.contains("oral") || f.contains("sublingual") || f.contains("bucal") { return "orale" }
            if f.contains("cutanea") && !f.contains("sub") || f.contains("topic") { return "cutanée" }
            return r.lowercased()
        }
    }

    // MARK: Espagne

    private struct Cima: Decodable {
        struct Named: Decodable { let nombre: String?; let cantidad: String?; let unidad: String? }
        struct Doc: Decodable { let tipo: Int?; let urlHtml: String? }
        let nombre: String?; let labtitular: String?
        let formaFarmaceutica: Named?
        let viasAdministracion: [Named]?
        let principiosActivos: [Named]?
        let excipientes: [Named]?
        let docs: [Doc]?
    }

    private static func spain(_ cn: String, _ barcode: String) async -> CatalogProduct? {
        guard let data = await get(URL(string: "https://cima.aemps.es/cima/rest/medicamento?cn=\(cn)")),
              let m = try? JSONDecoder().decode(Cima.self, from: data), let name = m.nombre else { return nil }
        var p = base(barcode, name: name.capitalized, brand: m.labtitular, country: "en:spain")
        var facts = MedicineFacts(cis: "es:\(cn)", form: (m.formaFarmaceutica?.nombre ?? "").lowercased(), routes: routes((m.viasAdministracion ?? []).compactMap(\.nombre)),
                                  actives: (m.principiosActivos ?? []).map { [$0.nombre, $0.cantidad, $0.unidad].compactMap { $0 }.joined(separator: " ") }, homeopathic: false)
        // La fiche ne cite que les excipients a declarer; le resume officiel les a tous.
        let docs = m.docs ?? []
        if let sheet = (docs.first { $0.tipo == 1 && $0.urlHtml != nil } ?? docs.first { $0.urlHtml != nil })?.urlHtml, let html = await get(URL(string: sheet)) {
            let page = spanishPage(String(decoding: html, as: UTF8.self))
            if let e = page.excipients { p.setPhotographedIngredients(e) }
            facts.sodiumMg = page.sodiumMg
        }
        if p.ingredientsText == nil, let some = m.excipientes, !some.isEmpty { p.setPhotographedIngredients(some.compactMap(\.nombre).joined(separator: ", ")) }
        p.medicine = facts
        return p
    }

    static func spanishPage(_ html: String) -> MedicinePage.Reading {
        let text = MedicinePage.plain(html[...]).replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        var out = MedicinePage.Reading()
        // Le titre est aussi dans le sommaire: la derniere fois est la bonne.
        if let a = text.ranges(of: #/6\.1\.? ?Lista de excipientes/#).last,
           let b = text.range(of: #"6\.2"#, options: .regularExpression, range: a.upperBound..<text.endIndex) {
            let list = text[a.upperBound..<b.lowerBound].trimmingCharacters(in: .whitespaces)
            if list.filter(\.isLetter).count >= 3, list.count < 6000 { out.excipients = list }
        }
        let f = PetLabel.fold(text)
        let doses = f.matches(of: #/([0-9]+(?:[.,][0-9]+)?) ?mg (?:\([^)]*\) )?de sodio\b/#).compactMap { m -> Double? in
            f[..<m.range.lowerBound].suffix(30).contains("menos de") ? nil : Double(m.1.replacingOccurrences(of: ",", with: "."))
        }.filter { $0 <= 5000 }
        out.sodiumMg = doses.max() ?? (f.contains("exento de sodio") || f.range(of: #"menos de 1 ?mmol|menos de 23 ?mg"#, options: .regularExpression) != nil ? 0 : nil)
        return out
    }

    // MARK: Etats-Unis

    private struct FDA: Decodable {
        struct Label: Decodable {
            struct Open: Decodable { let brand_name: [String]?; let manufacturer_name: [String]?; let route: [String]? }
            let openfda: Open?
            let inactive_ingredient: [String]?
            let active_ingredient: [String]?
            /// Medicaments sur ordonnance: noms, principe actif et excipients a la suite.
            let spl_product_data_elements: [String]?
        }
        let results: [Label]
    }

    /// Un NDC de 10 chiffres s'ecrit 4-4-2, 5-3-2 ou 5-4-1: le code ne dit pas lequel.
    static func ndcForms(_ n: String) -> [String] {
        let c = Array(n)
        return [(4, 8), (5, 8), (5, 9)].map { "\(String(c[0..<$0.0]))-\(String(c[$0.0..<$0.1]))-\(String(c[$0.1...]))" }
    }

    private static func america(_ ndc: String, _ barcode: String) async -> CatalogProduct? {
        var comps = URLComponents(string: "https://api.fda.gov/drug/label.json")!
        let forms = ndcForms(ndc).map { "openfda.package_ndc:\"\($0)\"" }
        comps.queryItems = [.init(name: "search", value: (["openfda.upc:\"\(barcode)\""] + forms).joined(separator: " OR ")), .init(name: "limit", value: "1")]
        guard let data = await get(comps.url), let m = try? JSONDecoder().decode(FDA.self, from: data).results.first, let name = m.openfda?.brand_name?.first else { return nil }
        var p = base(barcode, name: name.capitalized, brand: m.openfda?.manufacturer_name?.first, country: "en:united-states")
        if let list = m.inactive_ingredient?.first ?? m.spl_product_data_elements?.first {
            p.setPhotographedIngredients(list.replacingOccurrences(of: #"(?i)^\s*inactive ingredients?\s*:?\s*"#, with: "", options: .regularExpression))
        }
        let actives = m.active_ingredient?.first?.replacingOccurrences(of: #"(?i)^\s*active ingredients?\s*(\([^)]*\))?\s*:?\s*"#, with: "", options: .regularExpression)
        p.medicine = MedicineFacts(cis: "us:\(ndc)", form: "", routes: routes(m.openfda?.route ?? []), actives: [actives.map { String($0.prefix(200)) }].compactMap { $0 }, homeopathic: false)
        return p
    }

    private static func base(_ barcode: String, name: String, brand: String?, country: String) -> CatalogProduct {
        var p = CatalogProduct(barcode: barcode, source: .medicine, name: name)
        p.brand = brand; p.countries = [country]
        return p
    }
}
