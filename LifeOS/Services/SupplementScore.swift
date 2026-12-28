import Foundation

/// Methode "Compléments 2.0" (28 dec. 2026), calquee sur la repartition publiee par Yuka
/// (60 % valeur, 30 % additifs, 10 % bio), avec ce qui compte dans un complement:
///   - Additifs /50: meme table que les aliments;
///   - Dose /30: chaque vitamine, mineral ou actif connu, par portion, compare a une limite
///     officielle (EFSA, ANSES, reglement UE). Au-dela de la limite: 0, et note plafonnee a 49;
///   - Sucres /10: par portion;
///   - Pureté /10: matiere premiere ou lot controle par un organisme (Creapure, Informed Sport...),
///     ou bio. C'est la seule trace de la FABRICATION qu'une etiquette donne: l'usine, le solvant
///     ou les analyses n'y sont pas ecrits, donc la note ne les invente pas.
/// Une poudre d'un seul ingredient (creatine, glutamine...) se dose a la cuillere: sa dose est celle
/// que l'utilisateur prend, elle ne coute pas de points.
/// La note juge la composition, PAS l'efficacite ni l'interet pour une personne.
extension ProductScore {

    struct DoseRule {
        let name: String
        let terms: [String]
        /// En grammes par portion: tous les points jusqu'a `good`, la moitie jusqu'a `limit`, 0 apres.
        let good: Double, limit: Double
        /// Au-dela, un avis officiel deconseille: la note est plafonnee.
        let strict: Bool
        let source: String
    }

    static let doseRules: [DoseRule] = [
        .init(name: "Créatine", terms: ["creatine", "creatina", "kreatin", "kreatyna", "kreatiini"], good: 5, limit: 10, strict: false, source: "3 g par jour suffisent pour l'effet reconnu (EFSA 2011)"),
        .init(name: "Caféine", terms: ["cafeine", "caffeine", "cafeina", "koffein", "kofeina", "caffeina"], good: 0.2, limit: 0.4, strict: true, source: "200 mg par prise, 400 mg par jour (EFSA 2015)"),
        .init(name: "EGCG (thé vert)", terms: ["egcg", "epigallocatechin gallate", "epigallocatechine"], good: 0.3, limit: 0.8, strict: true, source: "atteintes du foie possibles dès 800 mg par jour (EFSA 2018)"),
        .init(name: "Monacoline K (levure de riz rouge)", terms: ["monacolin", "monacoline", "monacolina"], good: 0.001, limit: 0.003, strict: true, source: "moins de 3 mg par jour (règlement UE 2022/860)"),
        .init(name: "Mélatonine", terms: ["melatonine", "melatonin", "melatonina"], good: 0.001, limit: 0.002, strict: false, source: "1 mg suffit pour l'effet reconnu (EFSA 2011)"),
        .init(name: "Curcumine", terms: ["curcumine", "curcumin", "curcumina", "curcuminoid", "curcuminoides"], good: 0.153, limit: 0.3, strict: false, source: "153 mg par jour au plus pour 60 kg (ANSES 2022)"),
        .init(name: "Vitamine C", terms: ["vitamine c", "vitamin c", "vitamina c", "acide ascorbique", "ascorbic acid"], good: 1, limit: 2, strict: false, source: "1 g par jour sans effet indésirable connu (EFSA 2004)"),
        .init(name: "EPA et DHA", terms: ["epa", "dha", "eicosapentaenoic acid", "docosahexaenoic acid"], good: 2, limit: 5, strict: false, source: "jusqu'à 5 g par jour (EFSA 2012)"),
    ]

    /// Labels de controle de la matiere premiere ou de chaque lot (contaminants, dopage).
    static let purityLabels: [(terms: [String], name: String)] = [
        (["creapure"], "Creapure : créatine fabriquée en Allemagne, chaque lot analysé"),
        (["informed sport", "informed-sport", "informed choice"], "Informed Sport : lots testés"),
        (["nsf certified", "nsf sport"], "NSF : composition et contaminants vérifiés"),
        (["usp verified"], "USP : composition et pureté vérifiées"),
        (["kolner liste", "cologne list"], "Kölner Liste : lots testés"),
        (["en 17444", "nf v94-001", "sport protect"], "Norme antidopage EN 17444"),
        (["ifos"], "IFOS : huile de poisson testée (métaux lourds, oxydation)"),
    ]

    /// Dose d'un actif, en grammes, ecrite juste apres son nom ("Creatine Monohydrate 5 g").
    static func dose(of terms: [String], in text: String) -> Double? {
        var best: Double?
        for t in terms {
            let pattern = "(?<![a-z0-9])" + NSRegularExpression.escapedPattern(for: t) + #"(?![a-z0-9])[^0-9\n;]{0,40}?([0-9]+(?:[.,][0-9]+)?)\s?(mg|µg|mcg|ug|g)(?![a-z])"#
            guard let re = try? NSRegularExpression(pattern: pattern) else { continue }
            let ns = text as NSString
            for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                guard let v = Double(ns.substring(with: m.range(at: 1)).replacingOccurrences(of: ",", with: ".")) else { continue }
                let g = switch ns.substring(with: m.range(at: 2)) { case "mg": v / 1000; case "g": v; default: v / 1_000_000 }
                best = max(best ?? 0, g)
            }
        }
        return best
    }

    // MARK: Un seul ingredient

    private static let substances: [(name: String, terms: Set<String>)] = [
        ("Créatine", ["creatine", "creatina", "kreatin", "kreatyna", "kreatiini", "kreatine", "creatin"]),
        ("Glutamine", ["glutamine", "glutamina", "l-glutamine", "l-glutamina", "glutamin"]),
        ("Taurine", ["taurine", "taurina", "taurin"]),
        ("Citrulline", ["citrulline", "citrulina", "l-citrulline", "l-citrulina"]),
        ("Arginine", ["arginine", "arginina", "l-arginine", "l-arginina"]),
        ("Bêta-alanine", ["beta-alanine", "beta-alanina"]),
        ("Glycine", ["glycine", "glicina"]),
        ("Inuline", ["inuline", "inulin", "inulina"]),
        ("Psyllium", ["psyllium"]),
        ("Collagène", ["collagene", "collagen", "colageno", "kollagen"]),
    ]
    private static let plainWords: Set<String> = [
        "suplemento", "suplementos", "alimentar", "alimenticio", "complement", "alimentaire", "supplement", "supplements", "food", "dietary", "powder", "poudre", "polvo", "po", "pulver", "em", "en", "de", "da",
        "do", "of", "la", "le", "100", "%", "100%", "pure", "pur", "pura", "puro", "micronized", "micronised", "micronisee", "micronizada", "monohydrate", "monohydrat", "monohidrato", "monohidrat", "monohidratada",
        "mono-hidratada", "monoidratada", "monohydratee", "monohidratado", "creapure", "sem", "sin", "sans", "ohne", "senza", "sabor", "gout", "gosto", "neutro", "neutre", "neutral", "natural", "nature", "unflavoured",
        "unflavored", "gusto", "impact", "premium", "ultra", "vegan", "nutrition", "sport", "sports", "hydrolyse", "hidrolisado", "hydrolysed", "peptides", "peptidos", "marin", "marino", "marine", "bovine", "bovino",
        "g", "gr", "kg", "mesh", "200", "doses", "servings", "original", "bio",
    ]
    private static let formWords: Set<String> = ["caps", "capsulas", "capsule", "capsules", "cap", "gelules", "gelule", "comprimes", "comprimidos", "comp", "tabs", "tablets", "tabletas", "tabletten", "kapseln", "gomas", "gummies", "goma",
                                                 "barra", "barras", "bar", "bars", "gel", "ampolas", "drink", "bebida", "liquid", "liquido", "softgels", "effervescente", "efeverscente"]

    private static func tokens(_ s: String) -> [String] {
        PetLabel.fold(s).split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "-" && $0 != "%" }).map(String.init)
    }

    /// "Créatine monohydrate" -> Creatine. Nil des qu'un mot n'est pas explique: arome, melange,
    /// gelules (elles ont une enveloppe et des anti-agglomerants).
    static func pureSubstance(_ p: CatalogProduct) -> String? {
        let words = tokens(p.name + " " + (p.quantity ?? ""))
        guard !words.contains(where: formWords.contains), !p.name.contains("+"), !p.name.contains("&") || p.brand?.contains("&") == true else { return nil }
        if let list = p.ingredientsText {
            // "Creatina mono-hidratada (100 %). Pode conter vestígios de..."
            var t = PetLabel.fold(list)
            if let r = t.range(of: #"\b(pode conter|puede contener|may contain|peut contenir|kann spuren|puo contenere|contem|contains|allerg)"#, options: .regularExpression) { t = String(t[..<r.lowerBound]) }
            if t.filter(\.isLetter).count >= 3 {
                guard !t.contains(","), !t.contains(";") else { return nil }
                let w = tokens(t).filter { !$0.allSatisfy { $0.isNumber || $0 == "%" } }
                return substances.first { s in w.contains(where: s.terms.contains) && w.allSatisfy { s.terms.contains($0) || plainWords.contains($0) } }?.name
            }
        }
        let brand = Set(tokens(p.brand ?? "") + (p.brand.map { [$0.lowercased().filter(\.isLetter)] } ?? []))
        guard let s = substances.first(where: { s in words.contains(where: s.terms.contains) }) else { return nil }
        let left = words.filter { w in !s.terms.contains(w) && !plainWords.contains(w) && !brand.contains(w) && w.range(of: #"^\d+([.,]\d+)?(g|gr|kg|mg|x\d+g?)?$"#, options: .regularExpression) == nil }
        return left.isEmpty ? s.name : nil
    }

    // MARK: La note

    static func supplement(_ p: CatalogProduct) -> Result {
        let pure = pureSubstance(p)
        var (additives, flags, known) = additiveComponent(p)
        // Poudre vendue comme un seul ingredient, sans liste dans la base: rien d'autre a chercher.
        let assumed = !known && pure != nil
        if assumed { additives = Component(name: "Additifs", points: 30, max: 30, details: ["Vendu comme \(pure!.lowercased()) pure, sans autre ingrédient (d'après le nom, à vérifier sur le paquet)"]) }
        else if pure != nil { additives = Component(name: "Additifs", points: 30, max: 30, details: ["Un seul ingrédient : \(pure!.lowercased())"]) }
        let additivesC = Component(name: "Additifs", points: ((additives.points ?? 0) * 50 / 30).rounded(), max: 50, details: additives.details)

        var details: [String] = [], level = 0     // 0 = inconnu, 1 = bon, 2 = haut, 3 = trop
        func note(_ share: Int, _ text: String) { level = max(level, share); details.append(text) }
        for (k, v) in (p.micros ?? [:]).sorted(by: { $0.key < $1.key }) {
            guard let limit = upperLimits[k], let name = microNames[k], v > 0 else { continue }
            let share = v / limit
            // Plus de dix fois la limite: une erreur d'unite dans la base, pas un produit reel.
            guard share <= 10 else { details.append("\(name.capitalized) : valeur incohérente dans la base, ignorée"); continue }
            note(share > 1 ? 3 : share > 0.8 ? 2 : 1, "\(name.capitalized) : \(Int((share * 100).rounded())) % de l'apport maximal par jour (EFSA, adulte)")
            if share > 1 { flags.append(highDose(name, "Une portion dépasse l'apport maximal conseillé par l'EFSA pour un adulte, d'après la base. Vérifie sur le paquet.")) }
        }
        let text = PetLabel.fold(((p.actives ?? []) + [p.ingredientsText ?? "", p.name]).joined(separator: "\n"))
        for r in doseRules {
            // "Créatine 300 g" dans le nom est le poids du pot: seules les doses de l'etiquette comptent.
            guard let g = dose(of: r.terms, in: text), g <= r.limit * 6 else { continue }
            let over = g > r.limit
            note(over ? 3 : g > r.good ? 2 : 1, "\(r.name) : \(amount(g)) par portion. Repère : \(r.source)")
            if over, r.strict { flags.append(highDose(r.name.lowercased(), "Au-dessus du repère officiel : \(r.source).")) }
        }
        if level == 0, let pure { note(1, "Poudre d'un seul ingrédient : tu choisis la dose à la cuillère." + (pure == "Créatine" ? " 3 g par jour suffisent pour l'effet reconnu (EFSA)." : "")) }
        // "Monohydrate de créatine [95 %], arôme, édulcorant": une poudre aromatisee, dosee pareil.
        else if level == 0, let m = PetLabel.fold(p.ingredientsText ?? "").firstMatch(of: #/^[^,;0-9]{0,40}(?:creatin|kreatin)[^,;0-9]{0,30}[\(\[]?\s?([0-9]{2,3})(?:[.,][0-9]+)?\s?%/#), Double(m.1) ?? 0 >= 80, !tokens(p.name).contains(where: formWords.contains) {
            note(1, "\(m.1) % de créatine : tu choisis la dose à la cuillère. 3 g par jour suffisent pour l'effet reconnu (EFSA).")
        }
        // Dose ecrite sur l'etiquette, mais aucun organisme n'a fixe de repere pour cet actif.
        let written = level == 0 && (p.actives ?? []).contains { $0.range(of: #"[0-9]\s?(mg|µg|mcg|g|IU|mL|CFU|Billion|Million)"#, options: .regularExpression) != nil }
        let doseKnown = level > 0 || written
        let doseC = Component(name: "Dose", points: [15, 30, 15, 0][level], max: 30,
                              details: level > 0 ? details : details + [written ? "Doses écrites, mais aucun repère officiel pour ces actifs : mi-points" : "Doses inconnues : comptées à mi-points"])

        var sugarPts = 5.0, sugarText = "Sucres par portion inconnus : comptés à mi-points"
        if let s = p.nutriments.sugars, let g = s == 0 ? 0 : servingGrams(p) {
            let per = s * g / 100
            sugarPts = min(10, max(0, (5 - per) / 4 * 10)).rounded()
            sugarText = "\(fmt(per)) g de sucres par portion"
        } else if pure != nil { sugarPts = 10; sugarText = "Aucun sucre dans une poudre d'un seul ingrédient" }
        else if let list = p.ingredientsText, !hasTerm(PetLabel.fold(list), Self.sugarWords) { sugarPts = 10; sugarText = "Aucun sucre dans la liste des ingrédients" }
        let sugarC = Component(name: "Sucres", points: sugarPts, max: 10, details: [sugarText])

        let said = text + " " + PetLabel.fold([p.genericName ?? "", p.labels.joined(separator: " ").replacingOccurrences(of: "-", with: " ")].joined(separator: " "))
        let label = purityLabels.first { hasTerm(said, $0.terms) }?.name ?? (p.isOrganic ? "Label bio" : nil)
        let purityC = Component(name: "Pureté contrôlée", points: label == nil ? 0 : 10, max: 10,
                                details: [label ?? "Aucun contrôle indépendant écrit sur la fiche (Creapure, Informed Sport, NSF…). L'étiquette ne dit rien d'autre de la fabrication."])

        let total = Int((additivesC.points! + doseC.points! + sugarPts + purityC.points!).rounded())
        let sure = known && doseKnown
        return Result(outcome: .scored(min(100, max(0, total))), method: "Compléments", components: [additivesC, doseC, sugarC, purityC],
                      flags: flags, missing: (known || assumed ? [] : ["liste des ingrédients"]) + (doseKnown ? [] : ["doses par portion"]),
                      confidence: .init(level: sure ? .medium : .low,
                                        reason: (known ? "" : "Liste d'ingrédients absente. ") + (doseKnown ? "" : "Doses inconnues. ")
                                            + "La note juge la composition, pas l'efficacité."),
                      provisional: !sure)
    }

    private static let sugarWords = ["sucre", "sucres", "sugar", "sugars", "cane sugar", "acucar", "acucares", "azucar", "azucares", "zucker", "zucchero", "glucose", "dextrose", "fructose", "sucrose", "saccharose", "sacarose", "sirop", "syrup", "xarope",
                                     "jarabe", "honey", "miel", "mel", "maltodextrin", "maltodextrine", "maltodextrina", "glucosa", "frutose", "fructosa", "cukier", "cukr", "suiker", "socker", "sukker", "сахар", "цукор", "砂糖", "糖"]

    private static func highDose(_ name: String, _ reason: String) -> Flag {
        let title = "Dose élevée de \(name)"
        return Flag(code: title.lowercased(), name: title, level: .high, reason: reason)
    }

    private static func amount(_ g: Double) -> String { g >= 1 ? "\(fmt(g)) g" : g >= 0.001 ? "\(fmt((g * 100_000).rounded() / 100)) mg" : "\(fmt((g * 1_000_000).rounded())) µg" }
}
