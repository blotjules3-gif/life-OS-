import Foundation
import CoreGraphics
import ImageIO
import Vision

// MARK: - Completer une fiche de la base sans rien demander a l'utilisateur
//
// Demande de Theo (27 dec. 2026): "tout est noté". Trois etages, du plus sur au moins sur,
// et l'ecran dit toujours lequel a servi:
//   1. la base donne tout: note normale;
//   2. la base a la PHOTO de l'etiquette mais pas le texte (247 509 fiches francaises sans
//      ingredients sur environ 941 000): l'appareil la lit;
//   3. ni texte ni photo lisible: note ESTIMEE d'apres des produits semblables deja notes.
// Une fiche sans nom, sans categorie et sans photo reste sans note: rien ne la decrit.

/// Lecture automatique d'une photo d'etiquette de la base. Gardee a part: la base et ce
/// que l'utilisateur a saisi passent devant.
struct AutoLabel: Codable, Equatable {
    let barcode: String
    var ingredientsText: String?
    var nutriments: CatalogProduct.Nutriments?
    let readAt: Date
    /// Autre base ou meme produit sous un autre code. Nil = photo de l'etiquette.
    var origin: String?
    var isEmpty: Bool { ingredientsText == nil && nutriments == nil }
}

/// Mediane de produits semblables, tous notes sur des donnees completes.
struct ProductEstimate: Codable, Hashable {
    let key: String
    let value: Int
    let count: Int
    /// "yogurts" ou "yaourt fermier": ce qui a servi a trouver les semblables.
    let basis: String
    let nutriments: CatalogProduct.Nutriments
    let madeAt: Date

    static let minimum = 3
    /// Etiquettes trop larges pour comparer des produits.
    static let generic: Set<String> = [
        "non-food-products", "open-beauty-facts", "open-pet-food-facts", "incorrect-product-type", "plant-based-foods-and-beverages",
        "plant-based-foods", "beverages", "beverages-and-beverages-preparations", "snacks", "groceries", "null", "unknown",
        "dog-and-cat-food", "pet-food",
    ]

    /// Categories bien ecrites, de la plus precise a la plus large.
    static func categories(_ p: CatalogProduct) -> [String] {
        p.categories.reversed().filter { tag in
            tag.range(of: #"^[a-z]{2}:[a-z0-9-]+$"#, options: .regularExpression) != nil && !generic.contains(String(tag.dropFirst(3)))
        }
    }
    static func category(_ p: CatalogProduct) -> String? { categories(p).first }

    /// Recherches a essayer par le nom: trois mots utiles, puis les deux premiers un par un.
    static func nameQueries(_ p: CatalogProduct) -> [String] {
        let brand = Set(PetLabel.fold(p.brand ?? "").split(whereSeparator: { !$0.isLetter }).map(String.init))
        let stop: Set<String> = ["de", "du", "des", "la", "le", "les", "au", "aux", "et", "en", "pour", "sans", "avec", "the", "with", "produit", "nom"]
        let words = PetLabel.fold(p.name).split(whereSeparator: { !$0.isLetter }).map(String.init)
            .filter { $0.count >= 3 && !stop.contains($0) && !brand.contains($0) }
        guard let first = words.first else { return [] }
        let long = words.prefix(3).joined(separator: " ")
        return long == first ? [first] : [long] + words.prefix(2)
    }

    /// Cle de rangement: dix fiches vides nommees "Yaourt" partagent UNE requete.
    static func key(_ p: CatalogProduct) -> String? {
        // Un registre etranger ("db:HIRA|...") est le meme pour tous ses medicaments: c'est le code qui distingue.
        if p.isMedicine { return "medicine:\(p.medicine.flatMap { $0.cis.hasPrefix("db:") ? nil : $0.cis } ?? p.barcode)" }
        // Ni rayon ni nom: il reste le fabricant, ecrit dans le code.
        guard let what = category(p) ?? (p.isNameless ? nil : nameQueries(p).first) else { return p.barcode.count >= 12 ? "maker:\(p.barcode.prefix(9))" : nil }
        return "\(p.isCosmetic ? "beauty" : p.isSupplement ? "supplement" : p.source.rawValue):\(what)"
    }

    func under(_ key: String) -> ProductEstimate { .init(key: key, value: value, count: count, basis: basis, nutriments: nutriments, madeAt: madeAt) }

    /// Nil sous trois produits: une moyenne de deux ne dit rien.
    static func make(key: String, basis: String, from similar: [CatalogProduct], now: Date = Date()) -> ProductEstimate? {
        // Notes completes de preference; sinon les provisoires, jamais une estimation.
        let all = similar.compactMap { p -> (Int, CatalogProduct, Bool)? in
            let r = ProductScore.evaluate(p)
            guard let v = r.value, !r.estimated else { return nil }
            return (v, p, r.provisional)
        }
        let sure = all.filter { !$0.2 }
        let rated = sure.count >= minimum ? sure : all
        guard rated.count >= minimum, let value = median(rated.map { Double($0.0) }) else { return nil }
        func m(_ k: KeyPath<CatalogProduct.Nutriments, Double?>) -> Double? { median(rated.compactMap { $0.1.nutriments[keyPath: k] }) }
        return .init(key: key, value: Int(value.rounded()), count: rated.count, basis: basis,
                     nutriments: .init(energyKcal: m(\.energyKcal), proteins: m(\.proteins), carbohydrates: m(\.carbohydrates), sugars: m(\.sugars),
                                       fat: m(\.fat), saturatedFat: m(\.saturatedFat), fiber: nil, salt: m(\.salt)), madeAt: now)
    }

    /// Aliment brut (pomme, riz, lentilles) connu de la table officielle francaise.
    static func generic(_ p: CatalogProduct, key: String) -> ProductEstimate? {
        guard p.source == .food || p.source == .local, !p.isCosmetic, !p.isPetFood, !p.isSupplement else { return nil }
        let words = categories(p).prefix(2).map(CatalogProduct.plain) + (p.isNameless ? [] : nameQueries(p).prefix(1))
        guard let f = words.lazy.compactMap({ GenericFoods.best($0, cooked: false) }).first else { return nil }
        var q = CatalogProduct(barcode: p.barcode, source: .food, name: p.name)
        q.categories = p.categories
        // Aliment brut: lui-meme pour seul ingredient, donc aucun additif.
        q.ingredientsText = f.name
        q.nutriments = .init(energyKcal: f.kcal, proteins: f.protein, carbohydrates: f.carbs, sugars: f.sugars, fat: f.fat, saturatedFat: f.saturatedFat, fiber: f.fiber, salt: f.salt)
        guard let v = ProductScore.evaluate(q).value else { return nil }
        return .init(key: key, value: v, count: 1, basis: f.name, nutriments: q.nutriments, madeAt: Date())
    }

    /// Dernier recours pour un aliment qui a un nom ou un rayon: la note mediane de toute sa
    /// famille, mesuree sur 22 000 fiches de la base de l'app (`worldfood.sqlite`).
    static func broad(_ p: CatalogProduct, key: String) -> ProductEstimate? {
        guard !p.isNameless || category(p) != nil else { return nil }
        if p.isCosmetic { return .init(key: key, value: 88, count: 606, basis: "tous les cosmétiques", nutriments: .init(), madeAt: Date()) }
        guard p.source == .food || p.source == .local, !p.isPetFood else { return nil }
        let (value, count, what) = p.isBeverage ? (48, 1537, "toutes les boissons") : (49, 20607, "tous les aliments")
        return .init(key: key, value: value, count: count, basis: what, nutriments: .init(), madeAt: Date())
    }

    /// Produits du meme fabricant. Seulement s'ils se ressemblent: chez un fabricant qui fait
    /// du yaourt ET du chocolat, leur mediane ne dirait rien du produit scanne.
    static func maker(_ list: [CatalogProduct], key: String) -> ProductEstimate? {
        let rated = list.compactMap { p -> (Double, String)? in
            let r = ProductScore.evaluate(p)
            return r.estimated ? nil : r.value.map { (Double($0), r.method) }
        }
        // Une seule famille de produits, et la moitie du milieu dans 25 points.
        guard rated.count >= 5, let method = Dictionary(grouping: rated, by: \.1).max(by: { $0.value.count < $1.value.count }), method.value.count * 5 >= rated.count * 4 else { return nil }
        let v = method.value.map(\.0).sorted()
        guard v[v.count * 3 / 4] - v[v.count / 4] <= 25, let m = median(v) else { return nil }
        return .init(key: key, value: Int(m.rounded()), count: v.count, basis: "même fabricant", nutriments: .init(), madeAt: Date())
    }

    static func median(_ xs: [Double]) -> Double? {
        guard !xs.isEmpty else { return nil }
        let s = xs.sorted(), n = s.count
        return n % 2 == 1 ? s[n / 2] : (s[n / 2 - 1] + s[n / 2]) / 2
    }
}

// MARK: - Texte d'une etiquette

enum LabelText {
    private static let starts = ["ingredients", "ingredient", "ingredientes", "ingredienti", "zutaten", "ingredienten", "composition"]
    private static let ends = ["valeurs nutritionnelles", "valeur nutritive", "valeurs energetiques", "declaration nutritionnelle", "informations nutritionnelles",
                               "information nutritionnelle", "nutrition facts", "nutrition information", "a conserver", "conserver dans", "conservation :",
                               "conditions de conservation", "a consommer de preference", "conseils d'utilisation", "conseil d'utilisation",
                               "mode d'emploi", "precautions d'emploi", "fabrique en", "fabrique par", "conditionne par", "poids net", "best before",
                               "store in", "nahrwert", "durchschnittlich", "brennwert", "mindestens haltbar", "valori nutrizionali", "informacion nutricional",
                               "valor energetico", "declaracao nutricional", "voedingswaarde", "zutaten", "ingredientes", "ingredienti", "ingredienten"]

    /// La liste d'ingredients dans le texte lu. Nil si rien n'y ressemble: une photo floue
    /// ne doit pas donner "0 additif".
    static func ingredients(_ raw: String) -> String? {
        // Mots coupes en fin de ligne: "leci-\nthine".
        let joined = raw.replacingOccurrences(of: #"(\p{L})-\n(\p{Ll})"#, with: "$1$2", options: .regularExpression)
            .replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        let folded = PetLabel.fold(joined)
        // Le pliage garde la longueur, sauf "œ": sans correspondance sure, on lit le texte plie.
        let text = folded.count == joined.count ? joined : folded
        var from = folded.startIndex, marked = false
        if let r = (starts + WorldLabels.ingredientStarts).compactMap({ folded.range(of: $0) }).min(by: { $0.lowerBound < $1.lowerBound }) { from = r.upperBound; marked = true }
        let stop = (ends + WorldLabels.ingredientEnds).compactMap { folded.range(of: $0, range: from..<folded.endIndex)?.lowerBound }.min() ?? folded.endIndex
        let lo = text.index(text.startIndex, offsetBy: folded.distance(from: folded.startIndex, to: from))
        let hi = text.index(text.startIndex, offsetBy: folded.distance(from: folded.startIndex, to: stop))
        let body = text[lo..<hi].trimmingCharacters(in: CharacterSet.whitespaces.union(.init(charactersIn: ":;.,-/")))
        let letters = body.filter(\.isLetter).count, commas = body.filter { ",;•·、，،；".contains($0) }.count
        // Un seul ingredient ("Ingrédients : lait") est une vraie liste, si le mot y est.
        guard letters >= (marked ? 3 : 20), marked || commas >= 3 else { return nil }
        return String(body.prefix(3000))
    }

    /// Valeurs pour 100 g, seulement si elles tiennent debout ensemble.
    static func nutriments(_ rows: String) -> CatalogProduct.Nutriments? {
        var v = NutritionLabelParser.parse(rows)
        guard !v.isEmpty else { return nil }
        if WorldLabels.basis(WorldLabels.fold(rows)) == 100, WorldLabels.fold(rows).range(of: "kcal|ккал", options: .regularExpression) != nil { v.kcal = v.kcal.map { kilocalories($0, in: rows) } }
        let n = repaired(.init(energyKcal: v.kcal, proteins: v.proteins, carbohydrates: v.carbohydrates, sugars: v.sugars, fat: v.fat,
                               saturatedFat: v.saturatedFat, fiber: v.fiber, salt: v.salt))
        return coherent(n) ? n : nil
    }

    static func numbers(_ text: String) -> [Double] {
        WorldLabels.fold(text).matches(of: #/[0-9]+(?:[.,][0-9]+)?/#).compactMap { Double($0.0.replacingOccurrences(of: ",", with: ".")) }
    }

    /// "195 kJ / 46 kcal" lu 195 kcal: quand le tableau porte aussi la valeur 4,184 fois plus
    /// petite, c'est elle.
    static func kilocalories(_ k: Double, in text: String) -> Double {
        let seen = numbers(text), folded = WorldLabels.fold(text)
        let joules = folded.range(of: "kj|кдж|千焦", options: .regularExpression) != nil
        // Chine: seulement des kJ.
        if joules, folded.range(of: "kcal|ккал|千卡|大卡|calori", options: .regularExpression) == nil { return (k / 4.184).rounded() }
        guard joules, !seen.contains(where: { abs($0 - k * 4.184) < max(4, k * 0.05) }) else { return k }
        return seen.filter { abs($0 * 4.184 - k) < max(3, k * 0.015) }.min { abs($0 * 4.184 - k) < abs($1 * 4.184 - k) } ?? k
    }

    /// Une virgule mal lue ("3,3" lu "33") donne plus de sucres que de glucides, ou plus de
    /// graisses saturees que de graisses: la valeur impossible est jetee, pas les autres.
    static func repaired(_ n: CatalogProduct.Nutriments) -> CatalogProduct.Nutriments {
        var r = n
        if let s = n.saturatedFat, let f = n.fat, s > f + 0.5 { r.saturatedFat = nil }
        if let s = n.sugars, let c = n.carbohydrates, s > c + 0.5 { r.sugars = nil }
        return r
    }

    static func coherent(_ v: CatalogProduct.Nutriments) -> Bool {
        let grams = [v.sugars, v.saturatedFat, v.salt, v.proteins, v.fiber].compactMap { $0 }
        guard grams.allSatisfy({ (0...100).contains($0) }), grams.reduce(0, +) <= 101, (0...900).contains(v.energyKcal ?? 0) else { return false }
        // Les nutriments lus ne peuvent pas porter plus d'energie que l'energie lue.
        guard let kcal = v.energyKcal else { return true }
        return 4 * (v.sugars ?? 0) + 9 * (v.saturatedFat ?? 0) + 4 * (v.proteins ?? 0) <= kcal * 1.2 + 5
    }
}

enum LabelOCR {
    /// Morceaux a la meme hauteur reunis de gauche a droite (repere Vision: y vers le haut).
    /// Vision lit un tableau colonne par colonne: "Sel" et sa valeur arrivaient separes, et
    /// "Pour 100 ml" devenait 100 g de sel.
    static func rows(_ pieces: [(text: String, box: CGRect)]) -> String {
        var rows: [[(text: String, box: CGRect)]] = []
        for p in pieces.sorted(by: { $0.box.midY > $1.box.midY }) {
            if let last = rows.last?.last, abs(last.box.midY - p.box.midY) < min(last.box.height, p.box.height) / 2 {
                rows[rows.count - 1].append(p)
            } else { rows.append([p]) }
        }
        return rows.map { $0.sorted { $0.box.minX < $1.box.minX }.map(\.text).joined(separator: " ") }.joined(separator: "\n")
    }

    /// Photo ramenee a 2 400 px, redressee, puis lue sur l'appareil.
    static func read(_ data: Data, languages: [String]? = nil) -> [(text: String, box: CGRect)] { image(data).map { read($0, languages: languages) } ?? [] }

    static func image(_ data: Data) -> CGImage? {
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceThumbnailMaxPixelSize: 2400]
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }

    static func read(_ img: CGImage, languages: [String]? = nil) -> [(text: String, box: CGRect)] {
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.usesLanguageCorrection = true
        // Une langue que cet iPhone ne sait pas lire ferait echouer toute la lecture.
        let known = Set((try? req.supportedRecognitionLanguages()) ?? [])
        let wanted = (languages ?? WorldLabels.ocrLanguages(barcode: "")).filter { known.isEmpty || known.contains($0) }
        if !wanted.isEmpty { req.recognitionLanguages = wanted }
        do { try VNImageRequestHandler(cgImage: img, options: [:]).perform([req]) } catch { return [] }
        return (req.results ?? []).compactMap { o in o.topCandidates(1).first.map { ($0.string, o.boundingBox) } }
    }
}

// MARK: - Lecture des photos et estimation (reseau)

enum ProductCompletion {
    /// Ce qui manque a cette fiche et qu'une photo peut donner.
    static func wanted(_ p: CatalogProduct) -> Set<CatalogProduct.LabelPhoto.Kind> {
        // Une fiche courte n'a pas perdu sa liste: elle arrive avec le reseau.
        guard p.additivesKnown != true, !p.isPetFood, !p.isTobacco, p.source != .local, p.source != .medicine, p.isSummary != true else { return [] }
        var out = Set<CatalogProduct.LabelPhoto.Kind>()
        if p.ingredientsText == nil { out.insert(.ingredients) }
        if !p.isCosmetic, !p.isMedicine, p.source != .product, p.nutriscoreScore == nil,
           p.nutriments.energyKcal == nil || p.nutriments.sugars == nil || p.nutriments.saturatedFat == nil || p.nutriments.salt == nil {
            out.insert(.nutrition)
        }
        return out.intersection((p.labelPhotos ?? []).map(\.kind))
    }

    /// Une fiche sans nom a souvent une photo de face: l'appareil y lit le nom, qui sert a
    /// chercher des produits semblables. Il n'est pas affiche comme un nom sur.
    static func named(_ p: CatalogProduct) async -> CatalogProduct {
        guard p.isNameless, let url = p.labelPhotos?.first(where: { $0.kind == .front })?.url ?? p.imageURL,
              let (data, r) = try? await ProductCatalog.session.data(for: URLRequest(url: url, timeoutInterval: 15)), (r as? HTTPURLResponse)?.statusCode == 200 else { return p }
        let languages = WorldLabels.ocrLanguages(barcode: p.barcode)
        guard let photo = await Task.detached(priority: .utility, operation: { PackagePhoto(data: data, languages: languages) }).value else { return p }
        let seen = await PackageReader.read([photo])
        guard let name = seen.name else { return p }
        var q = p
        q.name = name; q.brand = p.brand ?? seen.brand
        if q.categories.isEmpty, let k = seen.kind { q.categories = k.tags }
        return q
    }

    /// Ce que le web sait en plus: le meme code dans une autre base, sinon le meme produit sous
    /// un autre code. Seulement ce qui manque, et seulement si ca donne une vraie note.
    static func fromTheWeb(_ p: CatalogProduct) async -> AutoLabel? {
        guard !p.isMedicine, !p.isPetFood, !p.isTobacco, p.alcoholDegree == nil, p.additivesKnown != true, !p.categories.contains(CatalogProduct.objectTag) else { return nil }
        func label(_ q: CatalogProduct, _ origin: String) -> AutoLabel? {
            var full = p
            if full.ingredientsText == nil, let t = q.ingredientsText { full.setPhotographedIngredients(t) }
            full.nutriments = full.nutriments.filled(with: q.nutriments)
            guard let mine = Optional(ProductScore.evaluate(full)), mine.value != nil, !mine.provisional else { return nil }
            return .init(barcode: p.barcode, ingredientsText: p.ingredientsText == nil ? q.ingredientsText : nil, nutriments: q.nutriments == .init() ? nil : q.nutriments, readAt: Date(), origin: origin)
        }
        var named = p
        if p.origin == nil, case .found(let q) = await OpenBarcodes.lookup(p.barcode) {
            if let l = label(q, OpenBarcodes.name) { return l }
            // La fiche n'a pas de nom, l'autre base en a un: il sert a chercher le jumeau.
            if p.isNameless { named.name = q.name; named.brand = p.brand ?? q.brand }
        }
        guard let t = await OpenBarcodes.findTwin(of: named) else { return nil }
        return label(t, "le même produit sous un autre code (« \(t.name.prefix(60)) », \(t.barcode))")
    }

    /// Nil: panne reseau, a reessayer. Un `AutoLabel` vide: photo lue, rien d'exploitable.
    static func readLabel(_ p: CatalogProduct) async -> AutoLabel? {
        let kinds = wanted(p)
        var out = AutoLabel(barcode: p.barcode, readAt: Date())
        for photo in (p.labelPhotos ?? []) where kinds.contains(photo.kind) {
            guard let (data, resp) = try? await ProductCatalog.session.data(for: URLRequest(url: photo.url, timeoutInterval: 20)) else { return nil }
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if status == 429 || status >= 500 { return nil }
            guard status == 200 else { continue }
            let pieces = await Task.detached(priority: .utility) { LabelOCR.read(data, languages: WorldLabels.ocrLanguages(barcode: p.barcode, lang: photo.lang)) }.value
            switch photo.kind {
            case .ingredients: out.ingredientsText = LabelText.ingredients(pieces.map(\.text).joined(separator: "\n"))
            case .nutrition: out.nutriments = LabelText.nutriments(LabelOCR.rows(pieces))
            case .front: break
            }
        }
        return out
    }

    enum EstimateOutcome: Equatable { case made(ProductEstimate), impossible, unavailable }

    /// Produits de la meme categorie (sinon du meme nom), notes par la meme methode.
    static func estimate(_ p: CatalogProduct) async -> EstimateOutcome {
        guard let key = ProductEstimate.key(p) else { return .impossible }
        if p.isMedicine { return await MedicineCatalog.estimate(p, key: key) }
        let method = ProductScore.evaluate(p).method
        // Les complements bien renseignes sont dans la base alimentaire.
        let source: CatalogProduct.Source = p.isSupplement ? .food
            : p.source == .local ? (p.isCosmetic ? .beauty : p.isPetFood ? .pet : p.categories.contains(CatalogProduct.localHouseholdTag) ? .product : .food) : p.source
        func usable(_ list: [CatalogProduct]) -> [CatalogProduct] {
            list.filter { $0.barcode != p.barcode && $0.source == source && ProductScore.sameFamily(ProductScore.evaluate($0).method, method) }
        }
        var tries: [(basis: String, category: String?, query: String)] = []
        tries += ProductEstimate.categories(p).prefix(2).map { (CatalogProduct.plain($0), $0, "") }
        if let g = p.genericName { tries.append((g, nil, g)) }
        if !p.isNameless { tries += ProductEstimate.nameQueries(p).map { ($0, nil, $0) } }
        var answered = false
        for t in tries {
            // Les aliments passent par le moteur de recherche, qui n'a pas ce quota.
            if source != .food { guard await CatalogBudget.shared.takeSearch() else { return .unavailable } }
            var found = await ProductCatalog.similar(query: t.query, category: t.category, source: source)
            if found == nil {
                // 503 passager de la recherche: un seul nouvel essai.
                try? await Task.sleep(for: .seconds(2))
                found = await ProductCatalog.similar(query: t.query, category: t.category, source: source)
            }
            guard let list = found else { continue }
            answered = true
            if let e = ProductEstimate.make(key: key, basis: t.basis, from: usable(list)) { return .made(e) }
        }
        if let e = ProductEstimate.generic(p, key: key) { return .made(e) }
        // Un nom japonais ou russe ne trouve rien: Apple Intelligence dit ce que c'est.
        if source == .food, !p.isNameless, let kind = await PackageReader.kind(of: p.name) {
            let list = await ProductCatalog.similar(query: kind, category: nil, source: source) ?? []
            if let e = ProductEstimate.make(key: key, basis: kind, from: usable(list)) { return .made(e) }
        }
        guard source == .food else {
            guard answered || p.isCosmetic else { return .unavailable }
            return ProductEstimate.broad(p, key: key).map { .made($0) } ?? .impossible
        }
        guard let list = await ProductCatalog.neighbours(barcode: p.barcode) else { return .unavailable }
        if let e = ProductEstimate.maker(list, key: key) { return .made(e) }
        // On sait que c'est un aliment, rien de plus.
        return ProductEstimate.broad(p, key: key).map { .made($0) } ?? .impossible
    }
}

/// Complete en arriere-plan les produits visibles sans note complete: photo, puis estimation.
/// Un a la fois: lire une photo occupe le processeur.
@MainActor final class ProductCompleter {
    static let shared = ProductCompleter()
    private var queue: [CatalogProduct] = []
    private var asked: Set<String> = []
    private var running = false
    private let store: ProductStore
    init(store: ProductStore? = nil) { self.store = store ?? .shared }

    func request(_ p: CatalogProduct) {
        guard p.isSummary != true, !asked.contains(p.barcode) else { return }
        let r = ProductScore.evaluate(store.enriched(p))
        guard r.value == nil || r.provisional else { return }
        asked.insert(p.barcode)
        queue.append(p)
        guard !running else { return }
        running = true
        Task { await run() }
    }

    /// Nouvelle recherche: ce qui attendait pourra etre redemande.
    func dropQueued() { asked.subtract(queue.map(\.barcode)); queue = [] }
    var idle: Bool { !running }

    private func run() async {
        defer { running = false }
        while !queue.isEmpty { await complete(queue.removeFirst()) }
    }

    func complete(_ p: CatalogProduct) async {
        if store.autoLabel(for: p.barcode) == nil, let found = await ProductCompletion.fromTheWeb(store.enrichedByUser(p)) { store.saveAutoLabel(found) }
        if store.autoLabel(for: p.barcode) == nil, !ProductCompletion.wanted(store.enrichedByUser(p)).isEmpty {
            if let label = await ProductCompletion.readLabel(p) { store.saveAutoLabel(label) } else { asked.remove(p.barcode) }
        }
        // Une estimation ne sert que s'il n'y a toujours aucune note, et se refait chaque mois.
        let now = store.enriched(p), r = ProductScore.evaluate(now)
        let old = now.estimate.map { Date().timeIntervalSince($0.madeAt) > ProductStore.autoAge } ?? true
        guard r.value == nil || (r.estimated && old) else { return }
        // Rangee sous la cle de la fiche d'origine: le nom lu sur la photo ne sert qu'a chercher.
        let record = store.enriched(p), named = await ProductCompletion.named(record)
        switch await ProductCompletion.estimate(named) {
        case .made(let e): store.saveEstimate(ProductEstimate.key(record).map { e.under($0) } ?? e)
        case .impossible: break
        case .unavailable: asked.remove(p.barcode)
        }
    }
}
