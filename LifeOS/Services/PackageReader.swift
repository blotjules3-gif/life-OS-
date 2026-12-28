import Foundation
import CoreGraphics
import ImageIO

#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - Lire un emballage: nom, ingredients, valeurs, et donc une note
//
// Demande de Theo (27 dec. 2026): un produit absent des bases doit quand meme avoir une
// note, a partir de photos de l'emballage, avec une IA dans l'app. Trois lecteurs:
//   1. la lecture de texte de l'appareil (Vision) et nos regles: marche sur tout iPhone;
//   2. Apple Intelligence, sur l'appareil, quand l'iPhone l'a: comprend les tableaux a
//      plusieurs colonnes, les listes en plusieurs langues, et trouve le nom;
//   3. l'IA que l'utilisateur a configuree avec sa cle, quand il n'y a pas la 2.
// Une IA peut INVENTER une valeur: un nombre qui n'est pas ecrit dans le texte lu sur la
// photo est jete, et une liste d'ingredients sans rapport avec ce texte aussi.

struct PackageReading: Equatable {
    enum Kind: String, CaseIterable, Identifiable, Codable {
        case food, drink, supplement, cosmetic, household, pet, medicine
        var id: String { rawValue }
        var label: String {
            switch self {
            case .food: "Aliment"; case .drink: "Boisson"; case .supplement: "Complément"; case .cosmetic: "Cosmétique"
            case .household: "Produit ménager"; case .pet: "Aliment animal"; case .medicine: "Médicament"
            }
        }
        /// Etiquettes qui choisissent la methode de note d'une fiche locale.
        var tags: [String] {
            switch self {
            case .food: []; case .drink: ["en:beverages"]; case .supplement: ["en:dietary-supplements"]
            case .cosmetic: [CatalogProduct.localCosmeticTag]; case .household: [CatalogProduct.localHouseholdTag]
            case .pet: ["en:pet-food"]; case .medicine: ["en:medicines"]
            }
        }
        var hasNutrition: Bool { self == .food || self == .drink || self == .supplement }
    }

    var name: String?
    var brand: String?
    var kind: Kind?
    var ingredients: String?
    var nutriments: CatalogProduct.Nutriments?
    /// Quantite a laquelle se rapportent les valeurs lues par l'IA (portion americaine), et
    /// sodium en mg: servent seulement avant la conversion a 100 g.
    var basis: Double?
    var sodiumMg: Double?
    /// Qui a lu: "Apple Intelligence", "OpenAI"... Nil = lecture de texte seule.
    var engine: String?

    var isEmpty: Bool { name == nil && ingredients == nil && nutriments == nil }

    /// Remplit seulement les trous.
    func filled(with o: PackageReading) -> PackageReading {
        var r = self
        r.name = name ?? o.name; r.brand = brand ?? o.brand; r.kind = kind ?? o.kind
        r.ingredients = ingredients ?? o.ingredients
        r.nutriments = nutriments.map { n in o.nutriments.map { n.filled(with: $0) } ?? n } ?? o.nutriments
        r.engine = engine ?? o.engine
        return r
    }
}

/// Une photo et le texte que l'appareil y a lu.
struct PackagePhoto {
    let image: CGImage
    let pieces: [(text: String, box: CGRect)]
    var text: String { pieces.map(\.text).joined(separator: "\n") }
    var rows: String { LabelOCR.rows(pieces) }

    init?(data: Data, languages: [String]? = nil) {
        guard let img = LabelOCR.image(data) else { return nil }
        image = img
        pieces = LabelOCR.read(img, languages: languages)
    }
    init(image: CGImage, pieces: [(text: String, box: CGRect)]) { self.image = image; self.pieces = pieces }
}

enum PackageReader {

    /// Lecteur externe (cle de l'utilisateur): recoit les photos et la consigne, rend du JSON.
    typealias Remote = (_ photos: [PackagePhoto], _ prompt: String) async -> (text: String, engine: String)?

    static func read(_ photos: [PackagePhoto], useAppleIntelligence: Bool = true, remote: Remote? = nil) async -> PackageReading {
        let plain = rules(photos)
        guard photos.contains(where: { !$0.pieces.isEmpty }) || remote != nil else { return plain }
        var ai: PackageReading?
        if useAppleIntelligence { ai = await onDevice(photos) }
        // La cle de l'utilisateur sert quand Apple Intelligence n'est pas la ou n'a rien lu.
        if ai == nil || ai?.isEmpty == true, let remote, let r = await remote(photos, prompt(photos)) {
            ai = parse(r.text, engine: r.engine)
        }
        guard let ai else { return plain }
        return merge(ai: ai, plain: plain, photos: photos)
    }

    // MARK: 1. Regles, sans IA

    static func rules(_ photos: [PackagePhoto]) -> PackageReading {
        var r = PackageReading()
        r.ingredients = photos.compactMap { LabelText.ingredients($0.text) }.max { $0.count < $1.count }
        for p in photos {
            guard let n = LabelText.nutriments(p.rows) else { continue }
            r.nutriments = r.nutriments?.filled(with: n) ?? n
        }
        // Le nom est ecrit en gros, sur une photo qui n'est ni la liste ni le tableau.
        let front = photos.first { LabelText.ingredients($0.text) == nil && LabelText.nutriments($0.rows) == nil }
        r.name = front.flatMap { f in
            f.pieces.filter { $0.text.filter(\.isLetter).count >= 3 }.max { $0.box.height < $1.box.height }?.text.capitalized
        }
        return r
    }

    // MARK: 2. Apple Intelligence

    static let instructions = """
    Tu lis l'emballage d'un produit à partir du texte relevé sur ses photos. Recopie seulement ce qui est écrit. N'invente rien : une information absente reste vide.
    """

    static func prompt(_ photos: [PackagePhoto]) -> String {
        let text = photos.enumerated().map { "PHOTO \($0.offset + 1)\n\($0.element.rows.prefix(2600))" }.joined(separator: "\n\n").prefix(6500)
        return """
        \(instructions)
        Réponds UNIQUEMENT avec un objet JSON :
        {"name":"","brand":"","kind":"food|drink|supplement|cosmetic|household|pet|medicine","ingredients":"","kcal":null,"fat":null,"saturatedFat":null,"carbohydrates":null,"sugars":null,"salt":null,"proteins":null,"fiber":null,"sodium_mg":null,"basis":100}
        - ingredients : la liste complète, en français si elle existe, sinon dans une seule autre langue, sans la traduire.
        - Les nombres sont ceux de la colonne 100 g ou 100 ml, et basis vaut 100. S'il n'y a que la portion : recopie-les et mets le poids de la portion en g dans basis. L'énergie en kcal.

        Texte lu par l'appareil :
        \(text)
        """
    }

    static func onDevice(_ photos: [PackagePhoto]) async -> PackageReading? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *) { return await AppleLabelReader.read(photos) }
        #endif
        return nil
    }

    /// "アーモンドクッキー" -> "almond cookies". Nil sans Apple Intelligence.
    static func kind(of name: String) async -> String? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *) { return await AppleLabelReader.kind(of: name) }
        #endif
        return nil
    }

    // MARK: 3. Reponse JSON d'une IA externe

    static func parse(_ text: String, engine: String) -> PackageReading? {
        guard let a = text.firstIndex(of: "{"), let b = text.lastIndex(of: "}"), a < b,
              let o = try? JSONSerialization.jsonObject(with: Data(text[a...b].utf8)) as? [String: Any] else { return nil }
        func s(_ k: String) -> String? { clean(o[k] as? String) }
        func n(_ k: String) -> Double? {
            if let v = o[k] as? NSNumber { return v.doubleValue }
            return (o[k] as? String).flatMap { Double($0.replacingOccurrences(of: ",", with: ".")) }
        }
        var r = PackageReading(name: s("name"), brand: s("brand"), kind: s("kind").flatMap(PackageReading.Kind.init), ingredients: s("ingredients"), engine: engine)
        let v = CatalogProduct.Nutriments(energyKcal: n("kcal"), proteins: n("proteins"), carbohydrates: n("carbohydrates"), sugars: n("sugars"), fat: n("fat"), saturatedFat: n("saturatedFat"),
                                          fiber: n("fiber"), salt: n("salt"))
        if v != .init() { r.nutriments = v }
        r.basis = n("basis"); r.sodiumMg = n("sodium_mg")
        return r
    }

    static func clean(_ s: String?) -> String? {
        guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty,
              !["null", "none", "n/a", "inconnu", "vide", "unknown"].contains(t.lowercased()) else { return nil }
        return t
    }

    // MARK: Controle

    /// Ce que l'IA a dit, garde seulement s'il est ecrit sur la photo. Les regles
    /// remplissent les trous.
    static func merge(ai: PackageReading, plain: PackageReading, photos: [PackagePhoto]) -> PackageReading {
        let r = checked(ai, in: photos.map(\.rows).joined(separator: "\n"))
        var out = r.filled(with: plain)
        if let n = out.nutriments, !LabelText.coherent(n) { out.nutriments = r.nutriments.flatMap { LabelText.coherent($0) ? $0 : nil } ?? plain.nutriments }
        if out.ingredients == plain.ingredients, out.nutriments == plain.nutriments, out.name == plain.name { out.engine = nil }
        return out
    }

    /// Une reponse d'IA reduite a ce qui est ecrit dans `text` (photo ou page web), pour 100 g.
    static func checked(_ ai: PackageReading, in text: String) -> PackageReading {
        var r = ai
        if let list = ai.ingredients {
            // Le decoupage de la regle garde la liste telle qu'ecrite; l'IA choisit la langue.
            r.ingredients = written(list, in: text) ? list : nil
        }
        var raw = ai.nutriments ?? .init(), sodiumRead = ai.sodiumMg
        let folded = WorldLabels.fold(text)
        func says(_ p: String) -> Bool { folded.range(of: p, options: .regularExpression) != nil }
        // "糖質" = glucides moins les fibres, pas les sucres ("糖類").
        if says(WorldLabels.fold("糖質")), !says(WorldLabels.fold("糖類")) { raw.sugars = nil }
        // L'etiquette donne du sodium, pas du sel: la valeur mise dans "sel" est du sodium.
        if says(WorldLabels.sodium), !says(WorldLabels.salt) { sodiumRead = sodiumRead ?? raw.salt; raw.salt = nil }
        r.nutriments = grounded(raw, in: text)
        // La base est verifiee aussi: "100" ou un poids de portion ecrit sur le paquet.
        let seen = LabelText.numbers(text), basis = WorldLabels.basis(folded) ?? ai.basis.flatMap { b in seen.contains(b) ? b : nil }
        let sodium = sodiumRead.flatMap { s -> Double? in
            guard s > 0 ? seen.contains(where: { abs($0 - s) < 0.001 || abs($0 * 1000 - s) < 0.5 }) : WorldLabels.zeroIsWritten(WorldLabels.sodium, in: folded) else { return nil }
            // "0,4 g" de sodium recopie sans changer d'unite.
            return s > 0 && s < 5 && !says(#"(?<![0-9.,])"# + NSRegularExpression.escapedPattern(for: ProductScore.fmt(s)).replacingOccurrences(of: ",", with: "[.,]") + #"\s*mg"#) ? s * 1000 : s
        }
        if let basis, basis >= 2 { r.nutriments = (r.nutriments ?? (sodium == nil ? nil : .init())).map { WorldLabels.per100($0, basis: basis, sodiumMg: sodium) } }
        else { r.nutriments = nil }
        r.basis = nil; r.sodiumMg = nil
        if let name = ai.name, !written(name, in: text, share: 0.5) { r.name = nil }
        if let brand = ai.brand, !written(brand, in: text, share: 0.5) { r.brand = nil }
        return r
    }

    /// Part des mots de `s` presents dans le texte lu.
    static func written(_ s: String, in text: String, share: Double = 0.7) -> Bool {
        func words(_ t: String) -> [String] { PetLabel.fold(t).split(whereSeparator: { !$0.isLetter }).map(String.init).filter { $0.count >= 3 } }
        // Mot pour mot. Le japonais et le chinois n'ont pas d'espaces: compter les mots n'y dit rien.
        if s.count >= 3, PetLabel.fold(text).contains(PetLabel.fold(s)) { return true }
        let all = Set(words(text)), mine = words(s)
        guard !mine.isEmpty else { return PetLabel.fold(text).contains(PetLabel.fold(s)) }
        return Double(mine.filter(all.contains).count) >= share * Double(mine.count)
    }

    /// Chaque valeur doit etre un nombre lu sur la photo (l'energie peut venir des kJ).
    static func grounded(_ n: CatalogProduct.Nutriments, in text: String) -> CatalogProduct.Nutriments? {
        let seen = LabelText.numbers(text), folded = WorldLabels.fold(text)
        func ok(_ v: Double?, _ label: String) -> Double? {
            v.flatMap { v in v == 0 ? (WorldLabels.zeroIsWritten(label, in: folded) ? 0 : nil) : seen.contains { abs($0 - v) < 0.001 } ? v : nil }
        }
        let kcal = ok(n.energyKcal, WorldLabels.energy).map { LabelText.kilocalories($0, in: text) } ?? n.energyKcal.flatMap { k in seen.contains { $0 > 100 && abs($0 / 4.184 - k) < 2 } ? k : nil }
        let out = LabelText.repaired(.init(energyKcal: kcal, proteins: ok(n.proteins, WorldLabels.protein), carbohydrates: ok(n.carbohydrates, WorldLabels.carbs), sugars: ok(n.sugars, WorldLabels.sugar),
                                           fat: ok(n.fat, WorldLabels.fat), saturatedFat: ok(n.saturatedFat, WorldLabels.saturated), fiber: ok(n.fiber, WorldLabels.fibre),
                                           salt: ok(n.salt, WorldLabels.salt)))
        return out == .init() ? nil : out
    }
}

// MARK: - Apple Intelligence

#if canImport(FoundationModels)
@available(iOS 26.0, macOS 26.0, *)
@Generable
private struct GenericKind {
    @Guide(description: "Generic food in one to three English words, such as almond cookies. unknown if unclear.")
    var food: String
}

@available(iOS 26.0, macOS 26.0, *)
@Generable
private struct LabelFacts {
    @Guide(description: "Nom du produit écrit sur la face avant, sans la marque. Vide si absent.")
    var name: String
    @Guide(description: "Marque. Vide si absente.")
    var brand: String
    @Guide(description: "Type de produit", .anyOf(["food", "drink", "supplement", "cosmetic", "household", "pet", "medicine"]))
    var kind: String
    @Guide(description: "Liste complète des ingrédients, recopiée. Vide si absente.")
    var ingredients: String
    @Guide(description: "Poids en g auquel se rapportent les valeurs : 100 si le tableau a une colonne 100 g ou 100 ml, sinon le poids de la portion")
    var basis: Double?
    @Guide(description: "Énergie en kcal")
    var kcal: Double?
    @Guide(description: "Matières grasses en g")
    var fat: Double?
    @Guide(description: "Dont acides gras saturés en g")
    var saturatedFat: Double?
    @Guide(description: "Glucides en g")
    var carbohydrates: Double?
    @Guide(description: "Dont sucres en g")
    var sugars: Double?
    @Guide(description: "Sel en g")
    var salt: Double?
    @Guide(description: "Protéines en g")
    var proteins: Double?
    @Guide(description: "Fibres en g")
    var fiber: Double?
    @Guide(description: "Sodium en mg, si le tableau donne du sodium et pas du sel")
    var sodium: Double?
}

@available(iOS 26.0, macOS 26.0, *)
enum AppleLabelReader {
    /// Les photos en plus du texte: 1 valeur fausse de moins et 1 liste de plus sur 11 produits
    /// (`tools/yuko-bench/packaging.sh`), pour 2 secondes.
    nonisolated(unsafe) static var withImages = true
    static var isAvailable: Bool { SystemLanguageModel.default.isAvailable }

    static func kind(of name: String) async -> String? {
        guard isAvailable else { return nil }
        let session = LanguageModelSession(instructions: "You translate a grocery product name into the generic English name of that food, without any brand. If the name does not say what the product is, answer unknown.")
        guard let k = try? await session.respond(to: name, generating: GenericKind.self, options: GenerationOptions(sampling: .greedy)).content.food.lowercased(),
              k.count >= 3, k.count <= 40, !k.contains("unknown") else { return nil }
        return k
    }

    static func read(_ photos: [PackagePhoto]) async -> PackageReading? {
        guard isAvailable else { return nil }
        let rules = """
        \(PackageReader.instructions)
        La liste d'ingrédients : en français si elle existe, sinon dans une seule autre langue, sans la traduire.
        Les valeurs nutritionnelles : la colonne « pour 100 g » ou « pour 100 ml ». S'il n'y a que la portion (Serving size), recopie ses valeurs et donne son poids dans basis.
        """
        let session = LanguageModelSession(instructions: rules)
        let text = photos.enumerated().map { "PHOTO \($0.offset + 1)\n\($0.element.rows.prefix(2600))" }.joined(separator: "\n\n").prefix(6500)
        let options = GenerationOptions(sampling: .greedy)
        do {
            let f: LabelFacts
            if #available(iOS 27.0, macOS 27.0, *), withImages, SystemLanguageModel.default.capabilities.contains(.vision) {
                f = try await session.respond(generating: LabelFacts.self, options: options) {
                    "Texte lu sur l'emballage :\n\(text)\nLes photos :"
                    for p in photos.prefix(3) { Attachment(p.image) }
                }.content
            } else {
                f = try await session.respond(to: "Texte lu sur l'emballage :\n\(text)", generating: LabelFacts.self, options: options).content
            }
            var r = PackageReading(name: PackageReader.clean(f.name), brand: PackageReader.clean(f.brand), kind: .init(rawValue: f.kind),
                                   ingredients: PackageReader.clean(f.ingredients), engine: "Apple Intelligence")
            let n = CatalogProduct.Nutriments(energyKcal: f.kcal, proteins: f.proteins, carbohydrates: f.carbohydrates, sugars: f.sugars, fat: f.fat, saturatedFat: f.saturatedFat, fiber: f.fiber, salt: f.salt)
            if n != .init() { r.nutriments = n }
            r.basis = f.basis; r.sodiumMg = f.sodium
            return r
        } catch {
            AppLog.data.error("Yuko: lecture par Apple Intelligence impossible: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }
}
#endif
