import Foundation

// MARK: - Yuko : adequation aux objectifs personnels
//
// Deux questions DIFFERENTES, jamais melangees (audit du 29 sept apres le build 42):
// - la note LifeOS sur 100 dit la qualite generale du produit, la meme pour tous;
// - l'adequation dit si CE produit va dans le sens de TES objectifs. Elle ne donne
//   pas de chiffre, seulement un verdict par objectif, avec la valeur qui le fonde.
// Une donnee absente donne "inconnu", jamais "respecte".

enum ProductGoal: String, CaseIterable, Codable, Identifiable {
    case lessSugar, lessSalt, lessSaturatedFat, moreProtein, moreFiber, noSweeteners, lessProcessed
    case fragranceFree, sensitiveSkin, avoidRestricted

    var id: String { rawValue }

    var title: String {
        switch self {
        case .lessSugar: return "Moins de sucre"
        case .lessSalt: return "Moins de sel"
        case .lessSaturatedFat: return "Moins de graisses saturées"
        case .moreProtein: return "Plus de protéines"
        case .moreFiber: return "Plus de fibres"
        case .noSweeteners: return "Éviter les édulcorants"
        case .lessProcessed: return "Moins d'ultra-transformé"
        case .fragranceFree: return "Sans parfum"
        case .sensitiveSkin: return "Peau sensible (allergènes)"
        case .avoidRestricted: return "Éviter les ingrédients restreints"
        }
    }

    var icon: String {
        switch self {
        case .lessSugar: return "cube"
        case .lessSalt: return "aqi.low"
        case .lessSaturatedFat: return "drop"
        case .moreProtein: return "figure.strengthtraining.traditional"
        case .moreFiber: return "leaf"
        case .noSweeteners: return "nosign"
        case .lessProcessed: return "gearshape.2"
        case .fragranceFree: return "wind"
        case .sensitiveSkin: return "hand.raised"
        case .avoidRestricted: return "exclamationmark.shield"
        }
    }

    var forCosmetics: Bool { [.fragranceFree, .sensitiveSkin, .avoidRestricted].contains(self) }
}

/// Objectifs choisis par l'utilisateur, dans les UserDefaults (petits, sans
/// donnees de sante precises; la sauvegarde complete emporte les reglages).
enum ProductGoals {
    static let key = "yuko.goals"

    static func load(_ d: UserDefaults = .standard) -> Set<ProductGoal> {
        Set((d.stringArray(forKey: key) ?? []).compactMap(ProductGoal.init(rawValue:)))
    }

    static func save(_ goals: Set<ProductGoal>, _ d: UserDefaults = .standard) {
        d.set(goals.map(\.rawValue).sorted(), forKey: key)
    }
}

enum ProductFit {
    enum Status: String, Equatable { case ok, watch, against, unknown }

    struct Verdict: Equatable, Identifiable {
        var id: String { goal.rawValue }
        let goal: ProductGoal
        let status: Status
        let reason: String
    }

    struct Summary: Equatable {
        let verdicts: [Verdict]
        var ok: Int { verdicts.filter { $0.status == .ok }.count }
        var watch: Int { verdicts.filter { $0.status == .watch }.count }
        var against: Int { verdicts.filter { $0.status == .against }.count }
        var unknown: Int { verdicts.filter { $0.status == .unknown }.count }
        var line: String {
            var parts: [String] = []
            if ok > 0 { parts.append("\(ok) respecté\(ok > 1 ? "s" : "")") }
            if watch > 0 { parts.append("\(watch) à surveiller") }
            if against > 0 { parts.append("\(against) contraire\(against > 1 ? "s" : "")") }
            if unknown > 0 { parts.append("\(unknown) non vérifiable\(unknown > 1 ? "s" : "")") }
            return parts.joined(separator: " · ")
        }
    }

    /// Seuils "faible / eleve" des feux tricolores de la FSA (Royaume-Uni), pour 100 g
    /// ou, pour une boisson, pour 100 ml. Ce sont des reperes publics, pas une norme
    /// medicale personnalisee.
    struct Thresholds { let low: Double; let high: Double }
    static func thresholds(_ nutrient: ProductGoal, beverage: Bool) -> Thresholds? {
        switch (nutrient, beverage) {
        case (.lessSugar, false): return .init(low: 5, high: 22.5)
        case (.lessSugar, true): return .init(low: 2.5, high: 11.25)
        case (.lessSaturatedFat, false): return .init(low: 1.5, high: 5)
        case (.lessSaturatedFat, true): return .init(low: 0.75, high: 2.5)
        case (.lessSalt, false): return .init(low: 0.3, high: 1.5)
        case (.lessSalt, true): return .init(low: 0.3, high: 0.75)
        default: return nil
        }
    }

    /// Seuils affiches tels quels (22,5 et 11,25 ne s'arrondissent pas).
    static func exact(_ v: Double) -> String {
        v.formatted(.number.precision(.fractionLength(0...2)).locale(Locale(identifier: "fr_FR")))
    }

    static let sweeteners: Set<String> = ["e950", "e951", "e952", "e954", "e955", "e957", "e959", "e960", "e961", "e962", "e965", "e966", "e967", "e968", "e969"]

    /// Verdicts pour les objectifs qui s'appliquent a ce type de produit.
    static func evaluate(_ p: CatalogProduct, goals: Set<ProductGoal>) -> Summary {
        // Tes objectifs sont les tiens: ils ne s'appliquent pas a la gamelle du chat.
        guard p.source != .pet && p.source != .product else { return Summary(verdicts: []) }
        let applicable = ProductGoal.allCases.filter { goals.contains($0) && $0.forCosmetics == p.isCosmetic }
        return Summary(verdicts: applicable.map { verdict($0, p) })
    }

    static func verdict(_ goal: ProductGoal, _ p: CatalogProduct) -> Verdict {
        let unit = p.isBeverage ? "100 ml" : "100 g"
        let n = p.nutriments
        func limit(_ value: Double?, _ label: String) -> Verdict {
            guard let v = value, let t = thresholds(goal, beverage: p.isBeverage) else {
                return .init(goal: goal, status: .unknown, reason: "\(label) : valeur absente de la fiche.")
            }
            let base = "\(label) : \(frNumber(v)) g pour \(unit)"
            if v <= t.low { return .init(goal: goal, status: .ok, reason: "\(base), faible (≤ \(exact(t.low)) g).") }
            if v > t.high { return .init(goal: goal, status: .against, reason: "\(base), élevé (> \(exact(t.high)) g).") }
            return .init(goal: goal, status: .watch, reason: "\(base), moyen (entre \(exact(t.low)) et \(exact(t.high)) g).")
        }
        let flags = p.isCosmetic ? ProductScore.evaluate(p).flags : []
        switch goal {
        case .lessSugar: return limit(n.sugars, "Sucres")
        case .lessSalt: return limit(n.salt, "Sel")
        case .lessSaturatedFat: return limit(n.saturatedFat, "Graisses saturées")
        case .moreProtein:
            guard let v = n.proteins else { return .init(goal: goal, status: .unknown, reason: "Protéines : valeur absente de la fiche.") }
            // Allegation UE "riche en protéines" : au moins 20 % de l'energie.
            if let kcal = n.energyKcal, kcal > 0 {
                let share = v * 4 / kcal
                let base = "Protéines : \(frNumber(v)) g pour \(unit), \(Int((share * 100).rounded())) % de l'énergie"
                if share >= 0.2 { return .init(goal: goal, status: .ok, reason: "\(base) (riche, seuil UE 20 %).") }
                if share >= 0.12 { return .init(goal: goal, status: .watch, reason: "\(base) (source, seuil UE 12 %).") }
                return .init(goal: goal, status: .against, reason: "\(base) (sous le seuil UE de 12 %).")
            }
            return .init(goal: goal, status: .unknown, reason: "Protéines : \(frNumber(v)) g, mais énergie absente : part inconnue.")
        case .moreFiber:
            guard let v = n.fiber else { return .init(goal: goal, status: .unknown, reason: "Fibres : valeur absente de la fiche.") }
            let base = "Fibres : \(frNumber(v)) g pour \(unit)"
            // Allegations UE : "source" 3 g, "riche" 6 g pour 100 g.
            if v >= 6 { return .init(goal: goal, status: .ok, reason: "\(base) (riche, seuil UE 6 g).") }
            if v >= 3 { return .init(goal: goal, status: .watch, reason: "\(base) (source, seuil UE 3 g).") }
            return .init(goal: goal, status: .against, reason: "\(base) (sous le seuil UE de 3 g).")
        case .noSweeteners:
            let found = p.additives.map { CatalogProduct.plain($0).lowercased().replacingOccurrences(of: " ", with: "") }.filter(sweeteners.contains)
            if !found.isEmpty { return .init(goal: goal, status: .against, reason: "Contient : " + found.map { $0.uppercased() }.joined(separator: ", ") + ".") }
            if p.ingredientsText == nil { return .init(goal: goal, status: .unknown, reason: "Liste des ingrédients absente : impossible de vérifier.") }
            return .init(goal: goal, status: .ok, reason: "Aucun édulcorant dans les additifs déclarés.")
        case .lessProcessed:
            guard let nova = p.novaGroup else { return .init(goal: goal, status: .unknown, reason: "Groupe NOVA absent de la fiche.") }
            switch nova {
            case 4: return .init(goal: goal, status: .against, reason: "NOVA 4 : ultra-transformé.")
            case 3: return .init(goal: goal, status: .watch, reason: "NOVA 3 : transformé.")
            default: return .init(goal: goal, status: .ok, reason: "NOVA \(nova) : peu ou pas transformé.")
            }
        case .fragranceFree:
            if p.ingredientsText == nil { return .init(goal: goal, status: .unknown, reason: "Liste des ingrédients absente.") }
            return flags.contains { $0.code == "parfum" }
                ? .init(goal: goal, status: .against, reason: "Contient du parfum.")
                : .init(goal: goal, status: .ok, reason: "Pas de parfum dans la liste lue.")
        case .sensitiveSkin:
            if p.ingredientsText == nil { return .init(goal: goal, status: .unknown, reason: "Liste des ingrédients absente.") }
            let allergens = flags.filter { $0.level == .sensitivity && $0.code != "parfum" }.map(\.name)
            return allergens.isEmpty
                ? .init(goal: goal, status: .ok, reason: "Aucun des allergènes suivis par Re:solve dans la liste lue.")
                : .init(goal: goal, status: .against, reason: "Allergènes : " + allergens.joined(separator: ", ") + ".")
        case .avoidRestricted:
            if p.ingredientsText == nil { return .init(goal: goal, status: .unknown, reason: "Liste des ingrédients absente.") }
            let restricted = flags.filter { $0.level == .high }.map(\.name)
            return restricted.isEmpty
                ? .init(goal: goal, status: .ok, reason: "Aucun ingrédient restreint de la liste Re:solve trouvé.")
                : .init(goal: goal, status: .against, reason: "Restreint dans l'UE : " + restricted.joined(separator: ", ") + ".")
        }
    }

    /// Pourquoi une alternative est proposee: ecart de note et, pour un aliment,
    /// les ecarts nutritionnels qui comptent (seulement quand les deux valeurs existent).
    static func reasons(alternative a: CatalogProduct, versus p: CatalogProduct) -> [String] {
        var out: [String] = []
        if let va = ProductScore.evaluate(a).value, let vp = ProductScore.evaluate(p).value, va > vp {
            out.append("Note \(va) contre \(vp)")
        }
        if p.isCosmetic {
            let fa = Set(ProductScore.evaluate(a).flags.map(\.code)), fp = Set(ProductScore.evaluate(p).flags.map(\.code))
            let gone = fp.subtracting(fa)
            if !gone.isEmpty { out.append("sans " + gone.sorted().joined(separator: ", ")) }
            return out
        }
        func diff(_ x: Double?, _ y: Double?, _ label: String, lowerIsBetter: Bool, min: Double) {
            guard let x, let y else { return }
            let d = x - y
            guard abs(d) >= min, (d < 0) == lowerIsBetter else { return }
            out.append("\(label) \(d < 0 ? "−" : "+")\(frNumber(abs(d))) g")
        }
        diff(a.nutriments.sugars, p.nutriments.sugars, "sucres", lowerIsBetter: true, min: 1)
        diff(a.nutriments.saturatedFat, p.nutriments.saturatedFat, "graisses saturées", lowerIsBetter: true, min: 0.5)
        diff(a.nutriments.salt, p.nutriments.salt, "sel", lowerIsBetter: true, min: 0.1)
        diff(a.nutriments.fiber, p.nutriments.fiber, "fibres", lowerIsBetter: false, min: 1)
        diff(a.nutriments.proteins, p.nutriments.proteins, "protéines", lowerIsBetter: false, min: 2)
        let addA = a.additives.count, addP = p.additives.count
        if a.ingredientsText != nil, p.ingredientsText != nil, addA < addP { out.append("\(addP - addA) additif\(addP - addA > 1 ? "s" : "") de moins") }
        return out
    }
}

// MARK: - Lecture d'un tableau nutritionnel photographie

/// Extrait les valeurs d'un texte OCR de tableau nutritionnel et les ramene a 100 g. Les
/// langues, les alphabets et la portion sont dans `WorldLabels`.
/// Ne remplit que ce qu'il lit clairement; l'utilisateur confirme chaque champ.
/// Sur une ligne, la PREMIERE valeur est prise: sur les etiquettes europeennes la
/// premiere colonne est "pour 100 g", la suivante "par portion". Quand l'en-tete dit
/// l'inverse, c'est la deuxieme.
enum NutritionLabelParser {
    struct Values: Equatable {
        var kcal: Double?; var sugars: Double?; var saturatedFat: Double?
        var salt: Double?; var proteins: Double?; var fiber: Double?
        var fat: Double?; var carbohydrates: Double?
        var isEmpty: Bool { [kcal, sugars, saturatedFat, salt, proteins, fiber].allSatisfy { $0 == nil } }
    }

    static func parse(_ text: String) -> Values {
        typealias W = WorldLabels
        let folded = W.fold(text)
        // Une portion sans son poids: ces valeurs ne peuvent pas etre comparees.
        guard let basis = W.basis(folded) else { return Values() }
        var v = Values(), sodium: Double?
        let column = folded.components(separatedBy: .newlines).contains { l in
            guard let hundred = l.range(of: #"100\s*(g|ml)\b"#, options: .regularExpression),
                  let portion = l.range(of: "portion|serving|porcion|porcao|porzione|portie", options: .regularExpression) else { return false }
            return portion.lowerBound < hundred.lowerBound
        } ? 1 : 0
        let lines = folded
            // L'en-tete "pour 100 g" n'est pas une valeur.
            .replacingOccurrences(of: #"(\b(pour|per|par|por|je|pro|voor|na|za)\s*|每\s*)?(?<![0-9])100\s*(g|ml|克|毫升|グラム|กรัม|г|мл)(?![0-9])"#, with: " ", options: .regularExpression)
            .components(separatedBy: .newlines)
        func has(_ line: String, _ pattern: String) -> Bool { line.range(of: pattern, options: .regularExpression) != nil }
        for (i, line) in lines.enumerated() where !has(line, W.misleading) {
            // Libelle et valeur sont parfois sur deux lignes dans l'OCR. La suivante ne
            // sert que si elle COMMENCE par un nombre: sinon c'est un autre nutriment.
            let next = i + 1 < lines.count ? lines[i + 1].trimmingCharacters(in: .whitespaces) : ""
            let here = line + (has(next, #"^<?\s*[0-9]"#) ? " " + next : "")
            func read(_ label: String) -> Double? { value(in: here, after: label, column: column) }
            if v.kcal == nil, has(line, W.energy) {
                // "394 kcal", "Énergie (kcal) 394", "Calories 230", ou seulement des kJ (Chine).
                v.kcal = number(before: "(kcal|ккал|千卡)", in: here, column: column) ?? number(before: "(kj|千焦|кдж)", in: here, column: column).map { ($0 / 4.184).rounded() }
                    ?? value(in: here, after: "kcal", column: column) ?? read(W.energy)
            }
            if v.saturatedFat == nil { v.saturatedFat = read(W.saturated) }
            if v.sugars == nil { v.sugars = read(W.sugar) }
            if v.proteins == nil { v.proteins = read(W.protein) }
            if v.fiber == nil { v.fiber = read(W.fibre) }
            if v.salt == nil { v.salt = read(W.salt) }
            if sodium == nil, let s = read(W.sodium) {
                // "160 mg" le plus souvent, "0,4 g" en Europe.
                sodium = has(here, #"[0-9]\s*(mg|毫克|มก|мг|ملغ|مجم)"#) || s >= 10 ? s : s * 1000
            }
            // "dont acides gras saturés" n'est pas la ligne des lipides.
            if v.fat == nil, !has(line, W.saturated) { v.fat = read(W.fat) }
            if v.carbohydrates == nil { v.carbohydrates = read(W.carbs) }
        }
        let n = W.per100(.init(energyKcal: v.kcal, proteins: v.proteins, carbohydrates: v.carbohydrates, sugars: v.sugars, fat: v.fat, saturatedFat: v.saturatedFat,
                               fiber: v.fiber, salt: v.salt), basis: basis, sodiumMg: sodium)
        return Values(kcal: n.energyKcal, sugars: n.sugars, saturatedFat: n.saturatedFat, salt: n.salt, proteins: n.proteins, fiber: n.fiber, fat: n.fat, carbohydrates: n.carbohydrates)
    }

    private static func value(in s: String, after label: String, column: Int) -> Double? {
        guard let r = s.range(of: label, options: .regularExpression) else { return nil }
        let rest = String(s[r.upperBound...])
        // Les pourcentages des apports de reference ne sont pas des grammes.
        let all = rest.matches(of: #/(?:<\s*)?([0-9]+(?:[.,][0-9]+)?)(?![0-9.,]*\s*%)/#).compactMap { Double($0.1.replacingOccurrences(of: ",", with: ".")) }
        return all.count > column ? all[column] : all.first
    }

    /// "1 650 kJ / 394 kcal": la valeur juste avant l'unite.
    private static func number(before unit: String, in s: String, column: Int) -> Double? {
        guard let re = try? NSRegularExpression(pattern: #"([0-9][0-9 ]*(?:[.,][0-9]+)?)\s*"# + unit) else { return nil }
        let all = re.matches(in: s, range: NSRange(s.startIndex..., in: s)).compactMap { m in
            Range(m.range(at: 1), in: s).flatMap { r -> Double? in
                var t = s[r].replacingOccurrences(of: " ", with: "")
                // "1,650 kJ" (anglais) est mille six cent cinquante.
                if t.range(of: #"^[0-9]{1,2}[.,][0-9]{3}$"#, options: .regularExpression) != nil { t = t.filter(\.isNumber) }
                return Double(t.replacingOccurrences(of: ",", with: "."))
            }
        }
        return all.count > column ? all[column] : all.first
    }
}

/// Valeurs pour 100 g en cours de saisie: tapees ou lues sur une photo, verifiees avant
/// d'etre gardees.
struct NutritionDraft: Equatable {
    enum Field: String, CaseIterable, Identifiable {
        case kcal, sugars, saturatedFat, salt, proteins, fiber
        var id: String { rawValue }
        var title: String {
            switch self {
            case .kcal: "Énergie (kcal)"; case .sugars: "Sucres (g)"; case .saturatedFat: "Graisses saturées (g)"
            case .salt: "Sel (g)"; case .proteins: "Protéines (g)"; case .fiber: "Fibres (g)"
            }
        }
        var spoken: String {
            switch self {
            case .kcal: "énergie"; case .sugars: "sucres"; case .saturatedFat: "graisses saturées"
            case .salt: "sel"; case .proteins: "protéines"; case .fiber: "fibres"
            }
        }
        /// 100 g de matiere grasse pure font 900 kcal; aucun nutriment ne depasse 100 g.
        var maximum: Double { self == .kcal ? 900 : 100 }
    }

    var values: [Field: String] = [:]
    private(set) var fromPhoto: Set<Field> = []
    private(set) var readMessage = ""

    init() {}
    init(_ n: CatalogProduct.Nutriments) {
        let known: [(Field, Double?)] = [(.kcal, n.energyKcal), (.sugars, n.sugars), (.saturatedFat, n.saturatedFat),
                                         (.salt, n.salt), (.proteins, n.proteins), (.fiber, n.fiber)]
        for (f, v) in known { if let v { values[f] = AmountInput.format(v) } }
    }

    var isEmpty: Bool { values.values.allSatisfy { $0.trimmingCharacters(in: .whitespaces).isEmpty } }

    /// Ne remplace JAMAIS un champ deja rempli; dit ce qui a ete lu.
    mutating func apply(_ text: String) {
        let v = NutritionLabelParser.parse(text)
        apply(.init(energyKcal: v.kcal, proteins: v.proteins, sugars: v.sugars, saturatedFat: v.saturatedFat, fiber: v.fiber, salt: v.salt))
    }

    mutating func apply(_ v: CatalogProduct.Nutriments) {
        let read: [(Field, Double?)] = [(.kcal, v.energyKcal), (.sugars, v.sugars), (.saturatedFat, v.saturatedFat),
                                        (.salt, v.salt), (.proteins, v.proteins), (.fiber, v.fiber)]
        var filled: [String] = []
        for (f, value) in read {
            guard let value, (values[f] ?? "").isEmpty else { continue }
            values[f] = AmountInput.format(value); fromPhoto.insert(f); filled.append(f.spoken)
        }
        readMessage = filled.isEmpty
            ? "Aucune valeur reconnue sur la photo. Tape-les à la main."
            : "Lu sur la photo : \(filled.joined(separator: ", ")). Vérifie chaque valeur (colonne « pour 100 g »)."
    }

    func problem(_ f: Field) -> String? {
        guard let t = values[f], !t.isEmpty else { return nil }
        let p = AmountInput.parse(t, rules: .optional)
        if let m = p.message { return m }
        if let v = p.value, v > f.maximum { return "\(f.title) : impossible pour 100 g (maximum \(Int(f.maximum)))." }
        return nil
    }
    var problem: String? { Field.allCases.lazy.compactMap { problem($0) }.first }

    var nutriments: CatalogProduct.Nutriments {
        func v(_ f: Field) -> Double? { problem(f) == nil ? AmountInput.parse(values[f] ?? "", rules: .optional).value : nil }
        return .init(energyKcal: v(.kcal), proteins: v(.proteins), sugars: v(.sugars),
                     saturatedFat: v(.saturatedFat), fiber: v(.fiber), salt: v(.salt))
    }
}
