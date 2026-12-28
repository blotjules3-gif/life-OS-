import UIKit
@preconcurrency import Vision

// MARK: - "Je prends le produit en photo, l'app le retrouve"
//
// Demande de Theo (28 dec. 2026). Du plus sur au moins sur:
//   1. un code-barres visible sur la photo: c'est le produit, sans discussion;
//   2. pas de texte et un fruit reconnu par l'appareil: fiche de l'aliment brut;
//   3. le texte du paquet, lu sur l'appareil, cherche dans le catalogue et dans l'app;
//   4. si rien ne ressort, la photo part vers notre serveur, qui nomme le produit et l'oublie.
// Un doute se montre: plusieurs produits sont proposes, jamais un choix fait en silence.

struct PhotoFinding: Equatable {
    enum Kind: Equatable { case code(String), produce(CatalogProduct), products([ShopCatalog.Hit]), nothing(String) }
    var kind: Kind
    /// Une seule reponse, sans ambiguite: la fiche s'ouvre directement.
    var sure = false
    /// Nom lu ou reconnu, pour l'afficher et relancer une recherche.
    var name: String?
}

enum PhotoFinder {

    /// Une seule fiche nettement devant les autres.
    /// `branded`: la marque lue sur la photo a deja departage les produits.
    static func isSure(_ hits: [ShopCatalog.Hit], branded: Bool = false) -> Bool {
        guard let first = hits.first, first.match >= (branded ? 0.7 : 0.8) else { return false }
        return hits.count == 1 || first.match - hits[1].match >= 0.15
    }

    /// Les mots ecrits en gros sur la face avant, du plus grand au plus petit. Le petit texte
    /// (adresse, mentions) ferait trouver n'importe quoi.
    static func headline(_ pieces: [(text: String, box: CGRect)], words limit: Int = 9) -> String {
        let named = pieces.filter { $0.text.filter(\.isLetter).count >= 3 }
        guard let top = named.map(\.box.height).max() else { return "" }
        var out: [String] = []
        for p in named.filter({ $0.box.height >= top * 0.5 }).sorted(by: { $0.box.height > $1.box.height }) {
            for w in p.text.split(whereSeparator: \.isWhitespace).map(String.init) where !out.contains(where: { $0.caseInsensitiveCompare(w) == .orderedSame }) { out.append(w) }
            if out.count >= limit { break }
        }
        return out.prefix(limit).joined(separator: " ")
    }

    /// Produits d'Open Food Facts et de l'app, sous la meme forme que ceux des magasins.
    static func hits(from list: [CatalogProduct], for query: String) -> [ShopCatalog.Hit] {
        let asked = Set(words(query))
        guard !asked.isEmpty else { return [] }
        return list.map { p in
            let own = Set(words(p.name + " " + (p.brand ?? "")))
            let share = Double(asked.intersection(own).count) / Double(asked.count)
            return .init(code: p.barcode, name: p.name, brand: p.brand, kind: nil, match: (share / (1 + 0.04 * Double(own.subtracting(asked).count)) * 100).rounded() / 100)
        }.filter { $0.match >= 0.4 }
    }

    static func words(_ s: String) -> [String] { PetLabel.fold(s).split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init).filter { $0.count >= 3 && !$0.allSatisfy(\.isNumber) } }

    static func merge(_ lists: [[ShopCatalog.Hit]]) -> [ShopCatalog.Hit] {
        var best: [String: ShopCatalog.Hit] = [:]
        for h in lists.joined() where h.match > (best[h.code]?.match ?? -1) { best[h.code] = h }
        return best.values.sorted { ($0.match, $1.name) > ($1.match, $0.name) }.prefix(8).map { $0 }
    }

    /// La marque et le type reconnus sur la photo passent avant la ressemblance des mots: dix marques
    /// vendent une « Creatine Creapure », une seule est sur ce pot.
    static func ranked(_ hits: [ShopCatalog.Hit], brand: String?, kind: String?) -> [ShopCatalog.Hit] {
        let asked = words(brand ?? "")
        return merge([hits.map { h in
            let own = Set(words((h.brand ?? "") + " " + h.name))
            var m = h.match
            if !asked.isEmpty, !asked.allSatisfy(own.contains) { m *= 0.5 }
            if let kind, let k = h.kind, k != kind, !(["food", "drink"].contains(k) && ["food", "drink"].contains(kind)) { m *= 0.75 }
            return .init(code: h.code, name: h.name, brand: h.brand, kind: h.kind, match: (m * 100).rounded() / 100)
        }])
    }

    // MARK: Lecture de la photo

    struct Look { var codes: [String] = []; var pieces: [(text: String, box: CGRect)] = []; var labels: [(String, Double)] = [] }

    static func look(_ image: CGImage) -> Look {
        var out = Look()
        let bars = VNDetectBarcodesRequest(), kinds = VNClassifyImageRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try? handler.perform([bars])
        out.codes = (bars.results ?? []).compactMap { $0.payloadStringValue.flatMap(Barcode.productCode) }
        guard out.codes.isEmpty else { return out }
        out.pieces = LabelOCR.read(image)
        try? handler.perform([kinds])
        out.labels = (kinds.results ?? []).filter { $0.confidence > 0.1 }.map { ($0.identifier, Double($0.confidence)) }
        return out
    }

    /// Un fruit seul: presque aucun texte sur la photo, et l'appareil en est sur.
    static func produce(_ look: Look) -> RawProduce.Item? {
        let letters = look.pieces.reduce(0) { $0 + $1.text.filter(\.isLetter).count }
        guard letters < 12 else { return nil }
        let named = look.labels.filter { !["fruit", "food", "vegetable", "produce", "citrus_fruit", "berry"].contains($0.0) }.compactMap { l in RawProduce.find(l.0).map { ($0, l.1) } }
        guard let first = named.max(by: { $0.1 < $1.1 }), first.1 >= 0.6 else { return nil }
        // Deux fruits aussi surs l'un que l'autre: le serveur departage.
        return named.contains { $0.0 != first.0 && $0.1 > first.1 - 0.15 } ? nil : first.0
    }

    static func find(_ image: UIImage) async -> PhotoFinding {
        guard let jpeg = image.jpegData(compressionQuality: 0.9), let cg = await Task.detached(priority: .userInitiated, operation: { LabelOCR.image(jpeg) }).value else {
            return .init(kind: .nothing(ShopCatalog.Failure.unreadable.message))
        }
        let seen = await Task.detached(priority: .userInitiated) { look(cg) }.value
        if let code = seen.codes.first { return .init(kind: .code(code), sure: true) }
        if let i = produce(seen), let p = RawProduce.product(i, photo: keep(cg)) { return .init(kind: .produce(p), sure: true, name: i.name) }

        let title = headline(seen.pieces)
        var found: [ShopCatalog.Hit] = []
        if words(title).count >= 2 {
            // Le catalogue repond en un tiers de seconde; les bases ouvertes attendent leur tour.
            found = await ShopCatalog.search(title) ?? []
            if isSure(found) { return .init(kind: .products(found), sure: true, name: title) }
        }
        guard let small = small(cg) else { return found.isEmpty ? .init(kind: .nothing(ShopCatalog.Failure.unreadable.message)) : .init(kind: .products(found), name: title) }
        switch await ShopCatalog.identify(jpeg: small, text: title) {
        case .success(let s):
            if s.type != .packaged {
                if let i = RawProduce.find(s.name_fr) ?? RawProduce.find(s.name_en), let p = RawProduce.product(i, photo: keep(cg)) {
                    return .init(kind: .produce(p), sure: s.type == .fresh && s.confidence >= 0.7, name: i.name)
                }
                let what = s.name_fr ?? s.name_en ?? "cet aliment"
                if s.type == .dish || s.type == .fresh { return .init(kind: .nothing("Reconnu : \(what). Il n'y a pas d'étiquette à noter. Pour un plat, utilise la photo de repas dans Nutrition."), name: what) }
                return found.isEmpty ? .init(kind: .nothing("Aucun produit reconnu sur cette photo. Cadre un seul produit, face avant.")) : .init(kind: .products(found), name: title)
            }
            let name = [s.brand, s.name].compactMap { $0 }.joined(separator: " ")
            var all = ranked(s.products + found, brand: s.brand, kind: s.kind), more: [ShopCatalog.Hit]? = []
            // Rien de ressemblant dans le catalogue: Open Food Facts connait d'autres marques.
            if (all.first?.match ?? 0) < 0.7, !name.isEmpty {
                more = await openSearch(name)
                all = ranked(s.products + found + (more ?? []), brand: s.brand, kind: s.kind)
            }
            if all.isEmpty, more == nil { return .init(kind: .nothing("Produit reconnu, mais la recherche n'a pas répondu. Réessaie dans un instant."), name: name) }
            if all.isEmpty { return .init(kind: .nothing("Produit reconnu, mais absent des bases. Scanne son code-barres, ou photographie ses ingrédients."), name: name.isEmpty ? nil : name) }
            return .init(kind: .products(all), sure: isSure(all, branded: s.brand != nil), name: name.isEmpty ? title : name)
        case .failure(let e):
            return found.isEmpty ? .init(kind: .nothing(e.message), name: title.isEmpty ? nil : title) : .init(kind: .products(found), name: title)
        }
    }

    /// Nil: ni le catalogue ni les bases ouvertes n'ont repondu.
    static func search(_ text: String) async -> [ShopCatalog.Hit]? {
        async let shops = ShopCatalog.search(text)
        async let open = openSearch(text)
        let (a, b) = await (shops, open)
        return a == nil && b == nil ? nil : merge([a ?? [], b ?? []])
    }

    private static func openSearch(_ text: String) async -> [ShopCatalog.Hit]? {
        // Ces bases mettent parfois 20 secondes: au-dela de 6, on montre ce qu'on a.
        let found = await withTaskGroup(of: ProductCatalog.Search?.self) { g in
            g.addTask { await ProductCatalog.search(text, kind: .all) }
            g.addTask { try? await Task.sleep(for: .seconds(6)); return nil }
            let first = await g.next() ?? nil
            g.cancelAll()
            return first
        }
        guard case .results(let list, _)? = found else { return nil }
        return hits(from: list, for: text)
    }

    /// 1 024 px suffisent pour lire une marque; environ 150 Ko.
    static func small(_ cg: CGImage) -> Data? {
        let side: CGFloat = 1024, w = CGFloat(cg.width), h = CGFloat(cg.height), k = min(1, side / max(w, h))
        let size = CGSize(width: (w * k).rounded(), height: (h * k).rounded())
        let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true
        let img = UIGraphicsImageRenderer(size: size, format: f).image { _ in UIImage(cgImage: cg).draw(in: CGRect(origin: .zero, size: size)) }
        for q in [0.6, 0.4, 0.25] { if let d = img.jpegData(compressionQuality: q), d.count <= 440_000 { return d } }
        return nil
    }

    /// La photo du fruit reste sur l'iPhone, dans la fiche.
    private static func keep(_ cg: CGImage) -> URL? {
        guard let d = small(cg) else { return nil }
        let dir = ProductPhoto.ownFolder
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(UUID().uuidString + ".jpg")
        return (try? d.write(to: url, options: .atomic)) == nil ? nil : url
    }
}
