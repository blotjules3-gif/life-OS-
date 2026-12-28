import Foundation

/// Note LifeOS d'un produit, sur 100, par une methode ecrite, versionnee et testee.
///
/// CE N'EST PAS LE SCORE YUKA. Yuka publie une repartition (nutrition 60 %,
/// additifs 30 %, bio 10 %) que LifeOS reprend pour les aliments, mais le calcul
/// de chaque partie est le notre, detaille ci-dessous, et nos donnees viennent
/// d'Open Food Facts / Open Beauty Facts, pas de Yuka.
///
/// Regles communes:
///   - Une donnee absente n'est JAMAIS remplacee par une valeur favorable. Sans les
///     quatre nutriments de base, pas de note sur 100: "non evalue", avec la liste de
///     ce qui manque.
///   - Seule la liste d'ingredients manque (aliments, eau, proteines en poudre): NOTE
///     PROVISOIRE. Les additifs sont inconnus, donc comptes a mi-points (15 sur 30,
///     jamais 30), et la note est toujours affichee comme provisoire.
///   - Il manque plus que ca (decision de Theo, 27 dec. 2026: "tout est noté"): NOTE
///     ESTIMEE, mediane de produits semblables notes sur des donnees completes. Elle est
///     toujours affichee "estimée" et ne sert jamais a proposer une alternative.
///   - Une fiche abregee (liste de recherche) n'est jamais notee: ses additifs ne sont
///     pas lus et son Nutri-Score peut etre perime.
///   - Le Nutri-Score A-E de la base n'entre PAS dans le calcul: on repart des
///     nutriments. Il est affiche a part, sous son vrai nom.
///   - Les preferences de l'utilisateur (regime, allergies) ne changent pas la note:
///     elles s'affichent a part.
enum ProductScore {

    static let version = "Re:solve Qualité 3.2 (27 déc. 2026)"

    struct Component: Equatable, Identifiable {
        var id: String { name }
        let name: String
        /// nil = pas evalue (donnee absente).
        let points: Double?
        let max: Double
        let details: [String]
    }

    enum Level: String, Equatable { case high = "élevé", moderate = "modéré", sensitivity = "sensibilité" }

    struct Flag: Equatable, Identifiable {
        var id: String { code }
        let code: String
        let name: String
        let level: Level
        let reason: String
    }

    struct Confidence: Equatable {
        enum Level: String, Equatable { case high = "élevée", medium = "moyenne", low = "faible" }
        let level: Level
        let reason: String
    }

    enum Outcome: Equatable {
        case scored(Int)
        case notEvaluated(String)
        case notApplicable(String)
    }

    struct Result: Equatable {
        let outcome: Outcome
        let method: String
        let components: [Component]
        let flags: [Flag]
        let missing: [String]

        /// Niveau de confiance de la note (cosmetiques pour l'instant): ce qui a ete
        /// EVALUE, pas seulement reconnu. nil = non renseigne.
        var confidence: Confidence? = nil

        /// Vrai quand la liste d'ingredients manque: additifs inconnus, comptes a mi-points.
        var provisional = false

        /// Vrai quand une valeur vient de produits semblables. Toujours provisoire aussi.
        var estimated = false

        var value: Int? { if case .scored(let v) = outcome { return v } else { return nil } }
        var label: String? { value.map(method == ProductScore.medicineMethod ? ProductScore.medicineLabel : ProductScore.label) }
    }

    static func label(_ v: Int) -> String {
        switch v {
        case 75...: return "Excellent"
        case 50...: return "Bon"
        case 25...: return "Médiocre"
        default: return "Mauvais"
        }
    }

    static let provisionalReason = "Liste d'ingrédients absente, additifs inconnus (comptés 15 sur 30)."

    static func evaluate(_ p: CatalogProduct) -> Result {
        if p.isSummary == true {
            return Result(outcome: .notEvaluated("Fiche abrégée : ses additifs n'ont pas pu être chargés. Rouvre-la quand la base répond."),
                          method: "Fiche abrégée", components: [], flags: [], missing: [])
        }
        if p.isTobacco {
            return Result(outcome: .scored(0), method: "Tabac", components: [Component(name: "Tabac", points: 0, max: 100, details: ["Cancérogène certain (CIRC, groupe 1), sans dose sûre"])],
                          flags: [], missing: [])
        }
        if p.categories.contains(CatalogProduct.objectTag) {
            return Result(outcome: .notApplicable("C'est un objet : rien à manger, à boire ni à mettre sur la peau. Il n'y a donc pas de composition à noter."), method: "Objet", components: [], flags: [], missing: [])
        }
        if let degree = p.alcoholDegree { return alcohol(p, degree) }
        var r = direct(p)
        if r.value == nil, let e = p.estimate { return estimated(p, r, e) }
        if p.autoRead == true, r.confidence?.level != .low {
            r.confidence = .init(level: .medium, reason: p.filledFrom.map { "Complété par \($0) : à vérifier sur le paquet." } ?? "Étiquette lue automatiquement sur la photo de la base : à vérifier sur le paquet.")
        }
        return r
    }

    /// "Alcool 1.0": 25 moins le degre, jamais au-dessus de 25. L'OMS (2023) et le CIRC (groupe
    /// 1) disent qu'aucune dose n'est sans risque; le sucre et le sel n'y changent rien.
    static func alcohol(_ p: CatalogProduct, _ degree: Double) -> Result {
        let v = Int(min(25, max(0, 25 - degree)).rounded())
        return Result(outcome: .scored(v), method: "Alcool",
                      components: [Component(name: "Alcool", points: Double(v), max: 100,
                                             details: ["\(fmt(degree)) % vol\(p.alcohol == nil ? " (degré habituel, absent de la fiche)" : "")", "Aucune dose sans risque pour la santé (OMS 2023, CIRC groupe 1)"])],
                      flags: [], missing: p.alcohol == nil ? ["degré d'alcool"] : [],
                      confidence: .init(level: p.alcohol == nil ? .low : .high, reason: "l'alcool décide de la note, pas la nutrition."), provisional: p.alcohol == nil)
    }

    /// Note sur les seules donnees de ce produit.
    private static func direct(_ p: CatalogProduct) -> Result {
        if p.isMedicine { return medicine(p) }
        if p.isCosmetic { return cosmetic(p) }
        if p.isPetFood { return petFoodAnySpecies(p) }
        // Des mueslis et de la creatine sont ranges dans la base des produits menagers:
        // le contenu de la fiche passe devant le rayon.
        if isProteinPowder(p) { return capped(proteinPowder(p)) }
        if p.isSupplement, !isFoodLike(p) { return capped(supplement(p)) }
        if p.source == .product || p.categories.contains(CatalogProduct.localHouseholdTag), p.nutriments.energyKcal == nil { return household(p) }
        if isPlainWater(p) { return capped(water(p)) }
        return capped(food(p))
    }

    /// Note estimee. Des valeurs connues sont gardees et seuls les trous sont remplis par
    /// la mediane; sans aucune valeur, la note est la mediane des notes.
    private static func estimated(_ p: CatalogProduct, _ r: Result, _ e: ProductEstimate) -> Result {
        // Une seule reference: la table Ciqual (aliment brut), pas des produits.
        let who = e.count == 1 ? "la table Ciqual (« \(e.basis) »)" : "\(e.count) produits semblables (« \(e.basis) »)"
        let foodMethods: Set<String> = ["Aliments", "Boissons", "Eau"]
        let n = p.nutriments
        if foodMethods.contains(r.method), [n.energyKcal, n.sugars, n.saturatedFat, n.salt].contains(where: { $0 != nil }) {
            var q = p
            q.nutriments = n.filled(with: e.nutriments)
            let s = direct(q)
            if s.value != nil {
                let holes = r.missing.filter { $0 != "liste des ingrédients" }.joined(separator: ", ")
                return Result(outcome: s.outcome, method: s.method, components: s.components, flags: s.flags, missing: r.missing,
                              confidence: .init(level: .low, reason: "Estimée : \(holes) absent(s) de la base, remplacé(s) \(e.count == 1 ? "d'après" : "par la médiane de") \(who)."),
                              provisional: true, estimated: true)
            }
        }
        // Un additif a risque eleve deja connu plafonne aussi une estimation.
        let cap = r.flags.contains { $0.level == .high } && !p.isCosmetic && !p.isMedicine ? highRiskCap : 100
        return Result(outcome: .scored(min(cap, e.value)), method: r.method, components: [], flags: r.flags, missing: r.missing,
                      confidence: .init(level: .low, reason: "Estimée : la fiche est presque vide. C'est la note \(e.count == 1 ? "d'après" : "médiane de") \(who), pas une mesure de ce produit."),
                      provisional: true, estimated: true)
    }

    /// Deux methodes dont les notes se comparent (une fiche sans categorie est lue comme
    /// "Aliments" meme quand c'est une boisson; un aliment animal sans espece aussi).
    static func sameFamily(_ a: String, _ b: String) -> Bool {
        let food: Set<String> = ["Aliments", "Boissons", "Eau"]
        if a == b || (food.contains(a) && food.contains(b)) { return true }
        return a.hasPrefix(petMethodVersion) && b.hasPrefix(petMethodVersion) && (a == petMethodVersion || b == petMethodVersion)
    }

    /// Espece inconnue: la plus BASSE des deux notes, provisoire. L'ecran propose de choisir.
    private static func petFoodAnySpecies(_ p: CatalogProduct) -> Result {
        let r = petFood(p)
        guard case .notEvaluated = r.outcome, petIdentity(p).species == nil else { return r }
        let both = PetLabel.Species.allCases.compactMap { sp -> Result? in
            var q = p
            var facts = q.petFacts ?? CatalogProduct.PetFacts()
            facts.userSpecies = sp
            q.petFacts = facts
            let x = petFood(q)
            return x.value == nil ? nil : x
        }
        guard both.count == PetLabel.Species.allCases.count, let low = both.min(by: { $0.value! < $1.value! }) else { return r }
        return Result(outcome: low.outcome, method: petMethodVersion, components: low.components, flags: low.flags, missing: r.missing,
                      confidence: .init(level: .low, reason: "Espèce inconnue : c'est la plus basse des notes chat et chien. Choisis l'espèce pour la note exacte."),
                      provisional: true)
    }

    /// Regle publique de Yuka, reprise telle quelle pour tout ce qui se mange ou se
    /// boit: un additif a risque eleve plafonne la note a 49, quelle que soit la
    /// nutrition.
    static func capped(_ r: Result) -> Result {
        guard let v = r.value, v > highRiskCap, r.flags.contains(where: { $0.level == .high }) else { return r }
        let names = r.flags.filter { $0.level == .high }.map(\.name).joined(separator: ", ")
        return Result(outcome: .scored(highRiskCap), method: r.method,
                      components: r.components + [Component(name: "Plafond", points: nil, max: 0,
                                                            details: ["Additif à risque élevé (\(names)) : note plafonnée à \(highRiskCap)/100 au lieu de \(v)"])],
                      flags: r.flags, missing: r.missing, confidence: r.confidence, provisional: r.provisional)
    }

    // MARK: - Aliments et boissons

    /// Nutrition sur 60, a partir des seuils publies du Nutri-Score (tableaux 2017
    /// de Sante publique France; penalite edulcorants des boissons reprise de la
    /// version 2023). Difference assumee: la part fruits/legumes/legumineuses est
    /// omise, la base ne la donne pas de facon fiable. Ecart brut = negatif -
    /// positif, de -10 a 44; note = 60 x (40 - ecart) / 50, bornee a 0...60.
    static func food(_ p: CatalogProduct) -> Result {
        let n = p.nutriments
        let beverage = p.isBeverage
        var missing: [String] = []
        if n.energyKcal == nil { missing.append("énergie") }
        if n.sugars == nil { missing.append("sucres") }
        if n.saturatedFat == nil { missing.append("graisses saturées") }
        if n.salt == nil { missing.append("sel") }

        let nutrition = nutritionComponent(p, missing: missing)
        let (additives, flags, additivesKnown) = additiveComponent(p)
        if !additivesKnown { missing.append("liste des ingrédients") }
        let organic = Component(name: "Bio", points: p.isOrganic ? 10 : 0, max: 10,
                                details: [p.isOrganic ? "Label bio déclaré" : "Aucun label bio déclaré"])
        let comps = [nutrition, additives, organic]

        guard let np = nutrition.points, let ap = additives.points else {
            return Result(outcome: .notEvaluated("Données insuffisantes pour une note sur 100."),
                          method: beverage ? "Boissons" : "Aliments", components: comps, flags: flags, missing: missing)
        }
        let total = Int((np + ap + (organic.points ?? 0)).rounded())
        return Result(outcome: .scored(min(100, max(0, total))), method: beverage ? "Boissons" : "Aliments",
                      components: comps, flags: flags, missing: missing,
                      confidence: additivesKnown ? nil : .init(level: .low, reason: provisionalReason), provisional: !additivesKnown)
    }

    static let highRiskCap = 49

    // MARK: - Nutrition (Nutri-Score 2023)

    enum NutriTable: String { case general = "aliments", beverage = "boissons", fats = "matières grasses, noix et graines" }

    /// Bornes des lettres (points Nutri-Score 2023) et leur traduction en points
    /// LifeOS sur 60: A en haut, E presque a zero. Les noeuds tombent entre deux
    /// lettres, la note est lineaire entre eux. Une lettre E vaut au plus 12/60:
    /// c'est ce qui manquait (l'ancienne echelle lineaire donnait 31/60 a un soda E).
    static func knots(_ t: NutriTable) -> [(Double, Double)] {
        switch t {
        case .general: return [(-10, 60), (0.5, 48), (2.5, 36), (10.5, 24), (18.5, 12), (28.5, 0)]
        case .fats:    return [(-15, 60), (-5.5, 48), (2.5, 36), (10.5, 24), (18.5, 12), (28.5, 0)]
        case .beverage: return [(-5, 48), (2.5, 36), (6.5, 24), (9.5, 12), (17.5, 0)]
        }
    }

    static func grade(_ score: Int, _ t: NutriTable) -> String {
        let s = Double(score)
        let k = knots(t)
        let letters = t == .beverage ? ["b", "c", "d", "e"] : ["a", "b", "c", "d", "e"]
        // Premier noeud (hors borne haute) depasse = la lettre.
        let bounds = Array(k.dropFirst().dropLast().map(\.0))
        for (i, b) in bounds.enumerated() where s < b { return letters[i] }
        return "e"
    }

    static func nutritionPoints(_ score: Int, _ t: NutriTable) -> Double {
        let s = Double(score), k = knots(t)
        if s <= k.first!.0 { return k.first!.1 }
        if s >= k.last!.0 { return 0 }
        for i in 1..<k.count where s <= k[i].0 {
            let (x0, y0) = k[i - 1], (x1, y1) = k[i]
            return (y0 + (s - x0) / (x1 - x0) * (y1 - y0)).rounded()
        }
        return 0
    }

    static let fatTags: Set<String> = ["en:fats", "en:vegetable-fats", "en:vegetable-oils", "en:olive-oils", "en:oils",
                                        "en:nuts", "en:nut-butters", "en:seeds", "en:butters", "en:margarines"]

    /// Table du Nutri-Score. Quand la base donne la lettre officielle, la table
    /// retenue est celle qui la redonne (un soda n'est jamais lu sur la table des
    /// aliments).
    static func table(for p: CatalogProduct, official: (Int, String)? = nil) -> NutriTable {
        var guess: NutriTable = p.isBeverage ? .beverage : (p.categories.contains(where: fatTags.contains) ? .fats : .general)
        if let (score, letter) = official, grade(score, guess) != letter {
            if let t = [NutriTable.beverage, .general, .fats].first(where: { grade(score, $0) == letter }) { guess = t }
        }
        return guess
    }

    static func nutritionComponent(_ p: CatalogProduct, missing: [String]) -> Component {
        if let score = p.nutriscoreScore, let letter = p.nutriscoreGrade {
            let t = table(for: p, official: (score, letter))
            let pts = nutritionPoints(score, t)
            return Component(name: "Nutrition", points: pts, max: 60, details: [
                "Nutri-Score 2023 officiel : \(letter.uppercased()) (\(score) points, tableau \(t.rawValue))",
                "Calculé par Open Food Facts, estimation fruits, légumes et légumineuses comprise",
                "Converti en \(Int(pts))/60 : A en haut de l'échelle, E au plus 12/60",
            ])
        }
        guard missing.isEmpty, let own = computeNutriScore(p) else {
            return Component(name: "Nutrition", points: nil, max: 60, details: ["Manque : " + missing.joined(separator: ", ")])
        }
        let t = table(for: p)
        let pts = nutritionPoints(own.score, t)
        return Component(name: "Nutrition", points: pts, max: 60, details: [
            "Nutri-Score 2023 calculé par Re:solve : \(grade(own.score, t).uppercased()) (\(own.score) points, tableau \(t.rawValue))",
        ] + own.details + [
            "Fruits, légumes et légumineuses : non renseignés, 0 point positif (la note peut être un peu sévère)",
            "Converti en \(Int(pts))/60",
        ])
    }

    /// Algorithme Nutri-Score 2023 (tableaux aliments et boissons; la table des
    /// matieres grasses reutilise celle des aliments, sans le ratio acides gras
    /// satures / lipides). Donnees exigees: energie, sucres, graisses saturees, sel.
    static func computeNutriScore(_ p: CatalogProduct) -> (score: Int, details: [String])? {
        let n = p.nutriments
        guard let kcal = n.energyKcal, let sugars = n.sugars, let sat = n.saturatedFat, let salt = n.salt else { return nil }
        let kj = kcal * 4.184
        let beverage = p.isBeverage
        let energyPts = beverage ? steps(kj, [30, 90, 150, 210, 240, 270, 300, 330, 360, 390])
                                 : steps(kj, [335, 670, 1005, 1340, 1675, 2010, 2345, 2680, 3015, 3350])
        let sugarPts = beverage ? steps(sugars, [0.5, 2, 3.5, 5, 6, 7, 8, 9, 10, 11])
                                : steps(sugars, [3.4, 6.8, 10, 14, 17, 20, 24, 27, 31, 34, 37, 41, 44, 48, 51])
        let satPts = steps(sat, [1, 2, 3, 4, 5, 6, 7, 8, 9, 10])
        let saltPts = steps(salt, stride(from: 0.2, through: 4.0, by: 0.2).map { ($0 * 10).rounded() / 10 })
        let sweetener = beverage && p.additives.contains(where: sweeteners.contains) ? 4 : 0
        let negative = energyPts + sugarPts + satPts + saltPts + sweetener
        let fiberPts = n.fiber.map { steps($0, [3.0, 4.1, 5.2, 6.3, 7.4]) } ?? 0
        let proteinPts = n.proteins.map { beverage ? steps($0, [1.2, 1.5, 1.8, 2.1, 2.4, 2.7, 3.0])
                                                   : steps($0, [2.4, 4.8, 7.2, 9.6, 12, 14, 17]) } ?? 0
        // Regle 2023: pour un aliment, les proteines ne comptent que si le negatif est < 11.
        let countedProtein = (beverage || negative < 11) ? proteinPts : 0
        var details = [
            "Énergie \(fmt(kcal)) kcal : \(energyPts) pt négatif",
            "Sucres \(fmt(sugars)) g : \(sugarPts)",
            "Graisses saturées \(fmt(sat)) g : \(satPts)",
            "Sel \(fmt(salt)) g : \(saltPts)",
        ]
        if sweetener > 0 { details.append("Édulcorant dans une boisson : 4") }
        details.append(n.fiber == nil ? "Fibres : non renseignées, 0 pt positif" : "Fibres \(fmt(n.fiber!)) g : \(fiberPts) pt positif")
        details.append(n.proteins == nil ? "Protéines : non renseignées, 0"
                       : "Protéines \(fmt(n.proteins!)) g : \(countedProtein)" + (countedProtein < proteinPts ? " (ne comptent pas : négatif ≥ 11)" : ""))
        return (negative - fiberPts - countedProtein, details)
    }

    /// Routage vers la methode "Eau": categorie eau, sans categorie ni ingredient
    /// d'eau aromatisee, et aucune valeur CONNUE qui contredise (sucre, energie,
    /// additif). Des valeurs absentes ne font pas une eau notee: `water()` exige
    /// ses donnees.
    static func isPlainWater(_ p: CatalogProduct) -> Bool {
        let flavoured = ["en:flavoured-waters", "en:sweetened-beverages", "en:artificially-sweetened-beverages",
                         "en:flavored-waters", "en:sodas"]
        guard p.isWater, !p.categories.contains(where: flavoured.contains) else { return false }
        let text = (p.ingredientsText ?? "").lowercased()
        guard !["arôme", "arome", "sucre", "sirop", "jus", "édulcorant", "edulcorant", "flavour", "sugar"].contains(where: text.contains)
        else { return false }
        if let s = p.nutriments.sugars, s > 0.5 { return false }
        if let e = p.nutriments.energyKcal, e > 1 { return false }
        return p.additives.isEmpty
    }

    /// Methode "Eau" (donnees exigees: energie ET sucres renseignes; sans liste des
    /// ingredients, note provisoire). Elle verifie que les valeurs sont celles d'une eau plate
    /// (<= 1 kcal, <= 0,5 g de sucre pour 100 ml) et qu'aucun additif n'est
    /// declare. Elle n'evalue PAS la mineralisation, les nitrates ni l'origine: la
    /// base ne les donne pas de facon fiable. Le bio ne s'applique pas: note sur 90
    /// ramenee a 100. Il manque une donnee: "non evalue", jamais 100 par defaut.
    static func water(_ p: CatalogProduct) -> Result {
        var missing: [String] = []
        if p.nutriments.energyKcal == nil { missing.append("énergie") }
        if p.nutriments.sugars == nil { missing.append("sucres") }
        guard missing.isEmpty else {
            if p.ingredientsText == nil { missing.append("liste des ingrédients") }
            return Result(outcome: .notEvaluated("Eau : il manque des données pour vérifier qu'il s'agit d'une eau plate sans additif."),
                          method: "Eau", components: [], flags: [], missing: missing)
        }
        let (additives, flags, known) = additiveComponent(p)
        let nutrition = Component(name: "Nutrition", points: 60, max: 60,
                                  details: ["Valeurs d'une eau plate : \(fmt(p.nutriments.energyKcal!)) kcal, \(fmt(p.nutriments.sugars!)) g de sucre"])
        let total = Int(((60 + (additives.points ?? 0)) / 90 * 100).rounded())
        return Result(outcome: .scored(total), method: "Eau", components: [nutrition, additives], flags: flags,
                      missing: known ? [] : ["liste des ingrédients"],
                      confidence: known ? nil : .init(level: .low, reason: provisionalReason), provisional: !known)
    }

    // MARK: - Complements

    static func isProteinPowder(_ p: CatalogProduct) -> Bool {
        let n = p.name.lowercased()
        if p.categories.contains(where: ["en:protein-powders", "en:whey-proteins"].contains)
            || n.contains("whey") || n.contains("protéine en poudre") || n.contains("protein powder") { return true }
        // "bodybuilding-supplements" contient aussi des yaourts, des barres et de la
        // creatine: seulement si la fiche a vraiment la densite d'une poudre.
        return p.categories.contains(where: ["en:bodybuilding-supplements", "en:protein-supplements"].contains)
            && (p.nutriments.proteins ?? 0) >= 40
    }

    /// Portion ecrite en grammes ou millilitres ("1 bar (40 g)" -> 40).
    static func servingGrams(_ p: CatalogProduct) -> Double? {
        p.servingSize?.lowercased().firstMatch(of: #/(\d+(?:[.,]\d+)?)\s*(?:g|ml)\b/#).flatMap { Double($0.1.replacingOccurrences(of: ",", with: ".")) }
    }

    /// Range dans les complements, mais mange comme un aliment (barre, yaourt, cereales):
    /// une vraie portion, ou un Nutri-Score sans portion connue.
    static func isFoodLike(_ p: CatalogProduct) -> Bool {
        if let g = servingGrams(p) { return g >= 20 && (p.nutriscoreScore != nil || p.nutriments.energyKcal != nil) }
        return p.nutriscoreScore != nil
    }

    /// Methode "Proteines en poudre 1.0" (whey, isolats, vegetales).
    /// Donnees exigees: proteines et sucres (sans liste des ingredients: provisoire).
    ///   - Proteines /50: densite pour 100 g, 0 a 40 g, 50 a 85 g, lineaire entre.
    ///   - Sucres /20: 20 jusqu'a 2 g, 0 a partir de 15 g, lineaire entre.
    ///   - Additifs /30: meme table que les aliments.
    /// Elle mesure la composition declaree. Elle n'evalue PAS l'efficacite, la
    /// qualite des acides amines, la contamination ni l'adaptation a une personne:
    /// la base ne donne pas ces informations.
    static func proteinPowder(_ p: CatalogProduct) -> Result {
        var missing: [String] = []
        if p.nutriments.proteins == nil { missing.append("protéines") }
        if p.nutriments.sugars == nil { missing.append("sucres") }
        let (additives, flags, known) = additiveComponent(p)
        guard missing.isEmpty, let pr = p.nutriments.proteins, let su = p.nutriments.sugars, let ap = additives.points else {
            if !known { missing.append("liste des ingrédients") }
            return Result(outcome: .notEvaluated("Protéine en poudre : données insuffisantes pour la méthode dédiée."),
                          method: "Protéines en poudre", components: [additives], flags: flags, missing: missing)
        }
        let proteinPts = min(50, max(0, (pr - 40) / 45 * 50)).rounded()
        let sugarPts = min(20, max(0, (15 - su) / 13 * 20)).rounded()
        let comps = [
            Component(name: "Protéines", points: proteinPts, max: 50, details: ["\(fmt(pr)) g pour 100 g (0 point à 40 g, 50 points à 85 g)"]),
            Component(name: "Sucres", points: sugarPts, max: 20, details: ["\(fmt(su)) g pour 100 g (20 points jusqu'à 2 g, 0 à 15 g)"]),
            additives,
        ]
        let total = Int((proteinPts + sugarPts + ap).rounded())
        return Result(outcome: .scored(min(100, max(0, total))), method: "Protéines en poudre",
                      components: comps, flags: flags, missing: known ? [] : ["liste des ingrédients"],
                      confidence: known ? nil : .init(level: .low, reason: provisionalReason), provisional: !known)
    }

    /// Apports maximaux tolerables par jour chez l'ADULTE (EFSA), en grammes. Magnesium:
    /// limite des complements seuls. Fer et manganese: niveau sans risque de l'EFSA.
    static let upperLimits: [String: Double] = [
        "vitamin-a": 0.003, "vitamin-d": 0.0001, "vitamin-e": 0.3, "vitamin-b6": 0.012, "vitamin-b9": 0.001,
        "calcium": 2.5, "magnesium": 0.25, "zinc": 0.025, "copper": 0.005, "selenium": 0.000255, "iodine": 0.0006,
        "iron": 0.04, "manganese": 0.008,
    ]
    static let microNames: [String: String] = [
        "vitamin-a": "vitamine A", "vitamin-d": "vitamine D", "vitamin-e": "vitamine E", "vitamin-b6": "vitamine B6",
        "vitamin-b9": "vitamine B9", "calcium": "calcium", "magnesium": "magnésium", "zinc": "zinc", "copper": "cuivre",
        "selenium": "sélénium", "iodine": "iode", "iron": "fer", "manganese": "manganèse",
    ]

    /// Methode "Compléments 1.0" (vitamines, mineraux, gelules, extraits).
    ///   - Additifs /60: meme table que les aliments, comptee double.
    ///   - Dose /30: chaque vitamine ou mineral connu, par portion, compare a l'apport
    ///     maximal EFSA. 30 sous 80 % de la limite, 15 au-dessus de 80 %, 0 au-dela de la
    ///     limite (et note plafonnee a 49). Aucune dose connue: 15, note provisoire.
    ///   - Sucres /10: par portion, 10 jusqu'a 1 g, 0 a partir de 5 g. Inconnus: 5.
    /// Elle juge la composition et la dose, PAS l'efficacite ni l'interet pour une personne.
    static func supplement(_ p: CatalogProduct) -> Result {
        let (additives, additiveFlags, known) = additiveComponent(p)
        var flags = additiveFlags
        let additivesC = Component(name: "Additifs", points: (additives.points ?? 0) * 2, max: 60, details: additives.details)

        var worst = 0.0, dose: [String] = []
        for (k, v) in (p.micros ?? [:]).sorted(by: { $0.key < $1.key }) {
            guard let limit = upperLimits[k], let name = microNames[k], v > 0 else { continue }
            let share = v / limit
            // Plus de dix fois la limite: une erreur d'unite dans la base, pas un produit reel.
            guard share <= 10 else { dose.append("\(name.capitalized) : valeur incohérente dans la base, ignorée"); continue }
            worst = max(worst, share)
            dose.append("\(name.capitalized) : \(Int((share * 100).rounded())) % de l'apport maximal par jour (EFSA, adulte)")
            if share > 1 {
                let title = "Dose élevée de \(name)"
                flags.append(Flag(code: title.lowercased(), name: title, level: .high,
                                  reason: "Une portion dépasse l'apport maximal conseillé par l'EFSA pour un adulte, d'après la base. Vérifie sur le paquet."))
            }
        }
        let doseKnown = worst > 0
        let dosePts: Double = !doseKnown ? 15 : worst > 1 ? 0 : worst > 0.8 ? 15 : 30
        let doseC = Component(name: "Dose", points: dosePts, max: 30, details: doseKnown ? dose : dose + ["Doses inconnues : comptées à mi-points"])

        var sugarPts = 5.0, sugarText = "Sucres par portion inconnus : comptés à mi-points"
        if let s = p.nutriments.sugars, let g = s == 0 ? 0 : servingGrams(p) {
            let per = s * g / 100
            sugarPts = min(10, max(0, (5 - per) / 4 * 10)).rounded()
            sugarText = "\(fmt(per)) g de sucres par portion"
        }
        let sugarC = Component(name: "Sucres", points: sugarPts, max: 10, details: [sugarText])
        let total = Int(((additivesC.points ?? 0) + dosePts + sugarPts).rounded())
        return Result(outcome: .scored(min(100, max(0, total))), method: "Compléments", components: [additivesC, doseC, sugarC],
                      flags: flags, missing: (known ? [] : ["liste des ingrédients"]) + (doseKnown ? [] : ["doses par portion"]),
                      confidence: .init(level: known && doseKnown ? .medium : .low,
                                        reason: (known ? "" : "Liste d'ingrédients absente. ") + (doseKnown ? "" : "Doses inconnues. ")
                                            + "La note juge la composition, pas l'efficacité."),
                      provisional: !known || !doseKnown)
    }

    /// Produits menagers: memes substances surveillees que les cosmetiques (allergenes
    /// et conservateurs a declarer dans l'UE sont les memes sur une lessive).
    static func household(_ p: CatalogProduct) -> Result {
        let r = cosmetic(p)
        let outcome: Outcome = r.value == nil ? .notEvaluated("Produit ménager : la base n'a pas sa composition. Photographie-la pour obtenir une note.") : r.outcome
        return Result(outcome: outcome, method: "Produits ménagers", components: r.components, flags: r.flags, missing: r.missing,
                      confidence: r.confidence, provisional: r.provisional)
    }

    // MARK: - Cosmetiques

    /// Liste de surveillance LifeOS: les SEULS ingredients evalues un par un.
    static let watchListVersion = "Liste de surveillance Re:solve 2.0"
    static let watchListSources = "Règlement (CE) n° 1223/2009 : annexes II (interdits) et III (restreints, allergènes à déclarer) relevées dans CosIng (Commission européenne, CC BY 4.0), plus des ingrédients commentés d'après les avis du SCCS."
    /// Nombre total d'ingredients evalues un par un (commentes + annexes CosIng).
    static var watchListCount: Int {
        Set(cosmeticTable.map(\.0)).union(CosmeticRegulation.entries.keys).count
    }

    /// Trois choses SEPAREES (audit du 29 sept apres le build 42):
    /// 1. **reconnu**: le nom existe (liste INCI CosIng ou referentiel LifeOS). Cela
    ///    dit ce qu'est l'ingredient, PAS s'il est sans risque;
    /// 2. **evalue**: l'ingredient est dans la liste de surveillance, avec un niveau
    ///    et une raison. Seuls ceux-la retirent des points (eleve 30, modere 10,
    ///    sensibilite 3);
    /// 3. **confiance**: part reconnue, taille de la formule, contexte d'usage
    ///    inconnu (rince ou non, concentration).
    /// La note dit donc "ce que la liste de surveillance trouve", jamais "sans danger".
    /// Sous 80 % d'ingredients reconnus la note est provisoire, sous 30 % il n'y en a pas.
    /// Une formule tres
    /// courte (1 ou 2 ingredients, tous reconnus) est notee avec une confiance faible
    /// au lieu d'etre exclue.
    static func cosmetic(_ p: CatalogProduct) -> Result {
        guard let text = p.ingredientsText, !text.isEmpty else {
            return Result(outcome: .notEvaluated("Liste des ingrédients absente : impossible de noter ce cosmétique."),
                          method: "Cosmétiques", components: [], flags: [], missing: ["liste des ingrédients"])
        }
        // "PARFUM/FRAGRANCE" est un seul ingredient: compte une fois.
        var seen = Set<String>()
        let tokens = inciTokens(text).map { CosmeticINCI.normalize($0) }
            .map { $0 == "fragrance" ? "parfum" : $0 }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
        var flags: [Flag] = []
        var unknown: [String] = []
        var restricted: [String] = []
        var evaluated = 0
        for t in tokens {
            if let (name, level, reason) = cosmeticTable.first(where: { t == $0.0 || t.contains($0.0) }) {
                evaluated += 1
                if !flags.contains(where: { $0.code == name }) {
                    flags.append(Flag(code: name, name: name.capitalized, level: level, reason: reason))
                }
            } else if let e = CosmeticRegulation.lookup(t) {
                // Annexes CosIng : interdit = eleve, allergene a declarer = sensibilite,
                // restreint = autorise sous conditions (concentration absente de
                // l'etiquette), donc signale sans retirer de points.
                evaluated += 1
                switch e.kind {
                case .prohibited:
                    flags.append(Flag(code: t, name: t.capitalized, level: .high,
                                      reason: "Interdit dans les cosmétiques dans l'UE (annexe II, n° \(e.ref))."))
                case .allergen:
                    flags.append(Flag(code: t, name: t.capitalized, level: .sensitivity,
                                      reason: "Allergène à déclarer dans l'UE (annexe III, n° \(e.ref)) : gênant si tu y es sensible."))
                case .restricted:
                    restricted.append("\(t) (n° \(e.ref))")
                }
            } else if !CosmeticINCI.isKnown(t) {
                unknown.append(t)
            }
        }
        let recognized = tokens.count - unknown.count
        let identifiedOnly = recognized - evaluated
        let coverage = tokens.isEmpty ? 0 : Double(recognized) / Double(tokens.count)
        let coverageLine = "\(recognized) ingrédient(s) reconnu(s) sur \(tokens.count) (\(CosmeticINCI.version))"
        let shortFormula = !tokens.isEmpty && tokens.count < CosmeticINCI.minimumRecognized && unknown.isEmpty
        let reliable = shortFormula || (recognized >= CosmeticINCI.minimumRecognized && coverage >= CosmeticINCI.minimumCoverage)
        // Entre 30 et 80 % reconnus: note provisoire, un ingredient inconnu compte a moitie.
        guard reliable || (recognized > 0 && coverage >= CosmeticINCI.provisionalCoverage) else {
            return Result(outcome: .notEvaluated("Trop d'ingrédients non reconnus pour noter ce cosmétique : \(coverageLine)."),
                          method: "Cosmétiques",
                          components: [Component(name: "Ingrédients", points: nil, max: 100,
                                                 details: [coverageLine, "Non reconnus : " + unknown.prefix(6).joined(separator: ", ")])],
                          flags: flags, missing: ["ingrédients reconnus (au moins 30 %)"])
        }
        let penalty = flags.reduce(0) { $0 + ($1.level == .high ? 30 : $1.level == .moderate ? 10 : 3) }
        let unknownCost = reliable ? 0 : Int((50 * (1 - coverage)).rounded())
        let pts = max(0, 100 - penalty - unknownCost)
        var details = [coverageLine]
        if unknownCost > 0 { details.append("Ingrédients non reconnus, comptés à moitié : -\(unknownCost)") }
        details += flags.isEmpty
            ? ["Aucun ingrédient de la \(watchListVersion) (\(watchListCount) entrées) trouvé dans cette liste."]
            : flags.map { "\($0.name) (\($0.level.rawValue)) : -\($0.level == .high ? 30 : $0.level == .moderate ? 10 : 3)" }
        if !restricted.isEmpty {
            details.append("Autorisés sous conditions (annexe III) : " + restricted.prefix(6).joined(separator: ", ") + ". La concentration n'est pas sur l'étiquette, donc aucun point retiré.")
        }
        if identifiedOnly > 0 {
            details.append("\(identifiedOnly) ingrédient(s) reconnu(s) mais pas évalué(s) un par un : ne pas être dans la liste de surveillance ne prouve pas qu'un ingrédient est sans risque.")
        }
        if !unknown.isEmpty { details.append("Non reconnus, donc non évalués : " + unknown.prefix(6).joined(separator: ", ")) }

        let confidence: Confidence
        if !reliable {
            confidence = .init(level: .low, reason: "Note provisoire : \(Int((coverage * 100).rounded())) % seulement des ingrédients reconnus.")
        } else if shortFormula {
            confidence = .init(level: .low, reason: "Formule très courte (\(tokens.count) ingrédient\(tokens.count > 1 ? "s" : "")) : peu d'éléments pour juger.")
        } else if coverage >= 0.95 {
            confidence = .init(level: .high, reason: "\(Int((coverage * 100).rounded())) % des ingrédients reconnus. Concentrations et usage (rincé ou non) inconnus.")
        } else {
            confidence = .init(level: .medium, reason: "\(Int((coverage * 100).rounded())) % des ingrédients reconnus : \(unknown.count) non évalué(s). Concentrations et usage inconnus.")
        }
        return Result(outcome: .scored(pts), method: "Cosmétiques",
                      components: [Component(name: "Ingrédients à surveiller", points: Double(pts), max: 100, details: details)],
                      flags: flags, missing: [], confidence: confidence, provisional: !reliable)
    }

    /// Decoupe une liste INCI en ingredients.
    /// - separateurs d'ingredients: virgule, point-virgule, puce "•", point final;
    /// - un nom commun entre parentheses AU MILIEU d'un nom est retire
    ///   ("Helianthus Annuus (Sunflower) Seed Oil" -> "helianthus annuus seed oil");
    /// - "/" et les parentheses restantes ne coupent que si le nom entier n'est pas
    ///   reconnu: "acrylates/c10-30 alkyl acrylate crosspolymer" est UN ingredient,
    ///   "aqua/water" en donne deux, tous deux connus.
    static func inciTokens(_ text: String) -> [String] {
        var t = text.lowercased()
            .replacingOccurrences(of: "®", with: "")
            .replacingOccurrences(of: "™", with: "")
        // Puces et titres en tete ("Ingrédients (dont ALLERGENES) Aqua"), retours a la ligne:
        // un nom peut etre coupe en fin de ligne, donc espace d'abord.
        t = t.replacingOccurrences(of: #"^\s*(ingr[ée]dients?|composition)\b\s*(\([^)]*\)\s*:?|:)\s*"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "·", with: ",").replacingOccurrences(of: "●", with: ",")
        // Codes de formule ("F.I.L. Z288697/2", "FIL B267999", "FLL C274733"): pas des ingredients.
        t = t.replacingOccurrences(of: #"\(?\s*\bf\.?\s*i?\.?\s*l\.?\s*l?\.?\s*[a-z]{0,2}\s*[0-9]{4,}[^,;)]*\)?"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\(([^()]*)\)\s*(?=[a-z])"#, with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\.(\s|$)"#, with: ",", options: .regularExpression)
        var out: [String] = []
        for piece in t.components(separatedBy: CharacterSet(charactersIn: ",;•")) {
            let whole = tidy(piece)
            if whole.isEmpty { continue }
            let n = CosmeticINCI.normalize(whole)
            // Une liste sans virgule, un ingredient par ligne.
            let lines = piece.components(separatedBy: "\n").map(tidy).filter { !$0.isEmpty }
            if lines.count > 1 {
                let known = lines.filter { CosmeticINCI.isKnown(CosmeticINCI.normalize($0)) }.count
                if known == lines.count || (known * 2 >= lines.count && !CosmeticINCI.isKnown(n)) { out += lines; continue }
            }
            if CosmeticINCI.isKnown(n) || cosmeticTable.contains(where: { n == $0.0 }) || CosmeticRegulation.lookup(n) != nil {
                out.append(whole); continue
            }
            out += piece.components(separatedBy: CharacterSet(charactersIn: "()[]*/.")).map(tidy).filter { !$0.isEmpty }
        }
        return out
    }

    /// Espaces ecrases; un morceau sans deux lettres ("2", "e") est un reste de ponctuation.
    private static func tidy(_ s: String) -> String {
        let x = s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return x.filter(\.isLetter).count >= 2 ? x : ""
    }

    // MARK: - Additifs

    /// Sur 30: 30 - 15 par additif "élevé" - 6 par "modéré", borne a 0.
    /// Ingredients inconnus: 15 au plus (mi-points), jamais 30/30 par defaut.
    static func additiveComponent(_ p: CatalogProduct)
        -> (Component, [Flag], known: Bool) {
        // Connu seulement avec la liste des ingredients: des etiquettes d'additifs
        // sans la liste ne disent pas qu'il n'y en a pas d'autres.
        let known = p.ingredientsText != nil || p.additivesKnown == true
        let flags: [Flag] = p.additives.compactMap { tag in
            let code = CatalogProduct.plain(tag).lowercased().replacingOccurrences(of: " ", with: "")
            guard let (name, level, reason) = additiveTable[code] else { return nil }
            return Flag(code: code.uppercased(), name: name, level: level, reason: reason)
        }
        let high = flags.filter { $0.level == .high }.count
        let moderate = flags.filter { $0.level == .moderate }.count
        let full = max(0, 30 - 15 * high - 6 * moderate)
        let pts = known ? full : min(unknownAdditivePoints, full)
        var details = [known ? "\(p.additives.count) additif(s) déclaré(s)"
                             : "Liste des ingrédients non renseignée : additifs inconnus, comptés à mi-points au plus"]
        details += flags.map { "\($0.code) \($0.name) (\($0.level.rawValue))" }
        return (Component(name: "Additifs", points: Double(pts), max: 30, details: details), flags, known)
    }

    static let unknownAdditivePoints = 15

    /// Additifs surveilles cites dans une liste d'ingredients PHOTOGRAPHIEE: la base ne
    /// les a pas releves, donc sans cette lecture un nitrite passait pour "0 additif".
    /// Cherche les codes ("E250", "E 150d") et les noms de la table.
    static func additives(inText text: String) -> [String] {
        let t = PetLabel.fold(text)
        var codes = t.matches(of: #/\be\s?-?\s?(\d{3,4}[a-z]?)\b(?!\s?(?:mg|g|ml|kcal|kj)\b)/#).map { "e" + String($0.1) }
        for (code, entry) in additiveTable {
            let name = PetLabel.fold(entry.0)
            if hasTerm(t, [name, name.hasSuffix("s") ? String(name.dropLast()) : name]) { codes.append(code) }
        }
        return Set(codes + WorldLabels.additives(in: text)).sorted().map { "en:\($0)" }
    }

    static let sweeteners: Set<String> = ["en:e950", "en:e951", "en:e952", "en:e954", "en:e955", "en:e960", "en:e961", "en:e962", "en:e969"]

    /// Classement LifeOS 2.0 d apres des avis publics (EFSA, CIRC, etiquetage UE). Un additif classe cancerogene possible (CIRC 2B) passe en risque eleve, comme chez Yuka.
    /// Il dit "a surveiller", pas "dangereux a toute dose".
    static let additiveTable: [String: (String, Level, String)] = [
        "e171": ("Dioxyde de titane", .high, "Interdit dans les aliments dans l'UE depuis 2022 (avis EFSA 2021)."),
        "e249": ("Nitrite de potassium", .high, "Nitrites : lien avec le cancer colorectal via la viande transformée (CIRC)."),
        "e250": ("Nitrite de sodium", .high, "Nitrites : lien avec le cancer colorectal via la viande transformée (CIRC)."),
        "e251": ("Nitrate de sodium", .high, "Nitrates : transformés en nitrites (avis EFSA 2017)."),
        "e252": ("Nitrate de potassium", .high, "Nitrates : transformés en nitrites (avis EFSA 2017)."),
        "e320": ("BHA", .high, "Classé cancérogène possible (CIRC groupe 2B)."),
        "e102": ("Tartrazine", .moderate, "Colorant avec mention obligatoire UE sur l'attention des enfants."),
        "e104": ("Jaune de quinoléine", .moderate, "Colorant avec mention obligatoire UE sur l'attention des enfants."),
        "e110": ("Jaune orangé S", .moderate, "Colorant avec mention obligatoire UE sur l'attention des enfants."),
        "e122": ("Azorubine", .moderate, "Colorant avec mention obligatoire UE sur l'attention des enfants."),
        "e124": ("Ponceau 4R", .moderate, "Colorant avec mention obligatoire UE sur l'attention des enfants."),
        "e129": ("Rouge allura", .moderate, "Colorant avec mention obligatoire UE sur l'attention des enfants."),
        "e150c": ("Caramel ammoniacal", .high, "Peut contenir du 4-MEI, classé cancérogène possible (CIRC groupe 2B)."),
        "e150d": ("Caramel au sulfite d'ammonium", .high, "Peut contenir du 4-MEI, classé cancérogène possible (CIRC groupe 2B)."),
        "e338": ("Acide phosphorique", .moderate, "Phosphates ajoutés : apports à limiter (réévaluation EFSA 2019)."),
        "e339": ("Phosphates de sodium", .moderate, "Phosphates ajoutés : apports à limiter (réévaluation EFSA 2019)."),
        "e340": ("Phosphates de potassium", .moderate, "Phosphates ajoutés : apports à limiter (réévaluation EFSA 2019)."),
        "e341": ("Phosphates de calcium", .moderate, "Phosphates ajoutés : apports à limiter (réévaluation EFSA 2019)."),
        "e450": ("Diphosphates", .moderate, "Phosphates ajoutés : apports à limiter (réévaluation EFSA 2019)."),
        "e451": ("Triphosphates", .moderate, "Phosphates ajoutés : apports à limiter (réévaluation EFSA 2019)."),
        "e452": ("Polyphosphates", .moderate, "Phosphates ajoutés : apports à limiter (réévaluation EFSA 2019)."),
        "e407": ("Carraghénanes", .moderate, "Émulsifiant étudié pour ses effets sur l'intestin."),
        "e433": ("Polysorbate 80", .moderate, "Émulsifiant étudié pour ses effets sur l'intestin."),
        "e466": ("Carboxyméthylcellulose", .moderate, "Émulsifiant étudié pour ses effets sur l'intestin."),
        "e951": ("Aspartame", .high, "Classé cancérogène possible (CIRC groupe 2B, 2023) ; DJA maintenue par l'OMS."),
    ]

    static let cosmeticTable: [(String, Level, String)] = [
        ("triclosan", .high, "Antibactérien restreint dans l'UE, perturbateur endocrinien suspecté."),
        ("butylparaben", .high, "Paraben restreint dans l'UE, perturbateur endocrinien suspecté."),
        ("propylparaben", .high, "Paraben restreint dans l'UE, perturbateur endocrinien suspecté."),
        ("isobutylparaben", .high, "Paraben interdit dans les cosmétiques dans l'UE."),
        ("isopropylparaben", .high, "Paraben interdit dans les cosmétiques dans l'UE."),
        ("butylphenyl methylpropional", .high, "Lilial : interdit dans les cosmétiques dans l'UE depuis 2022."),
        ("cyclotetrasiloxane", .high, "D4 : restreint dans l'UE (persistance dans l'environnement)."),
        ("hydroquinone", .high, "Interdit dans les cosmétiques de soin dans l'UE."),
        ("cyclopentasiloxane", .moderate, "D5 : restreint dans les produits rincés dans l'UE."),
        ("bht", .moderate, "Antioxydant surveillé (avis SCCS 2021)."),
        ("sodium lauryl sulfate", .moderate, "Tensioactif irritant pour certaines peaux."),
        ("dmdm hydantoin", .moderate, "Libère du formaldéhyde."),
        ("quaternium-15", .moderate, "Libère du formaldéhyde."),
        ("imidazolidinyl urea", .moderate, "Libère du formaldéhyde."),
        ("diazolidinyl urea", .moderate, "Libère du formaldéhyde."),
        ("methylisothiazolinone", .moderate, "Conservateur allergisant, restreint dans l'UE."),
        ("methylchloroisothiazolinone", .moderate, "Conservateur allergisant, restreint dans l'UE."),
        ("benzophenone-3", .moderate, "Filtre UV surveillé (avis SCCS 2021)."),
        ("homosalate", .moderate, "Filtre UV à concentration limitée dans l'UE (avis SCCS)."),
        ("parfum", .sensitivity, "Parfum : gênant si tu y es sensible, pas dangereux pour tous."),
        ("limonene", .sensitivity, "Allergène à déclarer dans l'UE : gênant si tu y es sensible."),
        ("linalool", .sensitivity, "Allergène à déclarer dans l'UE : gênant si tu y es sensible."),
        ("citral", .sensitivity, "Allergène à déclarer dans l'UE : gênant si tu y es sensible."),
        ("geraniol", .sensitivity, "Allergène à déclarer dans l'UE : gênant si tu y es sensible."),
        ("citronellol", .sensitivity, "Allergène à déclarer dans l'UE : gênant si tu y es sensible."),
        ("eugenol", .sensitivity, "Allergène à déclarer dans l'UE : gênant si tu y es sensible."),
        ("coumarin", .sensitivity, "Allergène à déclarer dans l'UE : gênant si tu y es sensible."),
        ("hexyl cinnamal", .sensitivity, "Allergène à déclarer dans l'UE : gênant si tu y es sensible."),
        ("benzyl salicylate", .sensitivity, "Allergène à déclarer dans l'UE : gênant si tu y es sensible."),
        ("alpha-isomethyl ionone", .sensitivity, "Allergène à déclarer dans l'UE : gênant si tu y es sensible."),
        ("benzyl alcohol", .sensitivity, "Allergène à déclarer dans l'UE : gênant si tu y es sensible."),
        ("benzyl benzoate", .sensitivity, "Allergène à déclarer dans l'UE : gênant si tu y es sensible."),
        ("farnesol", .sensitivity, "Allergène à déclarer dans l'UE : gênant si tu y es sensible."),
    ]

    // MARK: - Aides

    /// Nombre de seuils strictement depasses (seuils croissants).
    static func steps(_ value: Double, _ thresholds: [Double]) -> Int {
        thresholds.filter { value > $0 }.count
    }

    static func fmt(_ v: Double) -> String {
        // "18,0" s'affiche "18" ; sous 1, deux decimales (taurine 0,15 %, pas "0,1 %").
        var s = String(format: abs(v) < 1 ? "%.2f" : "%.1f", v)
        while s.contains("."), s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s.replacingOccurrences(of: ".", with: ",")
    }
}
