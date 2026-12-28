import Foundation

/// Methode "Autres animaux 1.0" (28 dec. 2026, Theo: « pour les animaux, je veux que tu notes tout »).
/// Meme idee que les autres notes: ce qui nourrit, moins ce qui n'a rien a y faire.
///   - Premier ingredient adapte a l'animal /40 (foin et herbes pour un lapin, graines pour un
///     oiseau, poisson ou algues pour un poisson);
///   - Fibres ou proteines /20, pour 100 g: fibres des herbivores (18 % et plus), proteines des
///     poissons (40 % et plus) et des autres (12 % et plus). Inconnues: mi-points;
///   - Additifs et colorants /20 (-8 chacun);
///   - Sucre ajoute /20 (sucre, miel, melasse).
/// Pas un avis veterinaire.
extension ProductScore {
    static let otherAnimalMethod = "Autres animaux 1.0"

    enum Diet: Equatable { case herbivore, seedEater, fish }

    static func diet(_ animal: String) -> Diet {
        let a = PetLabel.fold(animal)
        func has(_ l: [String]) -> Bool { l.contains(where: a.contains) }
        if has(["fish", "poisson", "peixe", "peces", "fische", "pesci", "aquarium", "koi", "betta"]) { return .fish }
        if has(["lapin", "cobaye", "cochon d'inde", "chinchilla", "octodon", "coelho", "conejo", "kaninchen", "meerschwein", "conigli", "rabbit", "guinea", "cheval", "chevaux", "horse", "pferd", "cavalo", "tortue", "tartaruga", "tortuga", "turtle", "schildkrot", "tartarughe"]) { return .herbivore }
        return .seedEater
    }

    private static let suited: [(diet: Diet, terms: [String])] = [
        (.herbivore, ["foin", "luzerne", "herbe", "herbes", "fleole", "phleum", "trefle", "feno", "alfalfa", "luzerna", "erva", "ervas", "heno", "hierba", "hierbas", "hay", "timothy", "timothy hay", "grass", "heu", "wiesenlieschgras", "graser", "krauter", "luzerneheu", "lucerne", "fieno", "erba", "erbe", "pissenlit"]),
        (.seedEater, ["millet", "graines", "graine", "alpiste", "tournesol", "avoine", "ble", "mais", "cereales", "sorgho", "milheto", "sementes", "alpista", "girassol", "aveia", "trigo", "milho", "cereais", "mijo", "semillas", "girasol", "avena", "maiz", "seeds", "sunflower", "sunflower seeds",
                      "oats", "wheat", "corn", "maize", "cereals", "hirse", "samen", "saaten", "sonnenblumenkerne", "getreide", "hafer", "weizen", "panico", "semi", "cereali", "canary seed", "peanuts", "cacahuetes", "larves", "mealworms", "insectes"]),
        (.fish, ["farine de poisson", "poisson", "poissons", "poissons et sous-produits de poisson", "crevettes", "krill", "algues", "spiruline", "farinha de peixe", "peixe", "algas", "camarao", "harina de pescado", "pescado", "gambas", "fish meal", "fish", "shrimp", "algae", "spirulina", "fisch", "fischmehl", "fisch und fischnebenerzeugnisse",
                 "algen", "krebstiere", "pesce", "farina di pesce", "alghe", "mollusques et crustaces", "molluscs and crustaceans", "moluscos e crustaceos", "insectes", "insects"]),
    ]
    private static let vaguePlants = ["sous-produits d'origine vegetale", "sous-produits vegetaux", "subprodutos de origem vegetal", "subproductos de origen vegetal", "derivatives of vegetable origin", "pflanzliche nebenerzeugnisse", "derivati di origine vegetale", "vegetaux", "legumes", "vegetables", "gemuse"]
    private static let petSugars = ["sucre", "sucres", "miel", "melasse", "sirop de glucose", "acucar", "acucares", "mel", "melaco", "azucar", "azucares", "melaza", "sugar", "sugars", "honey", "molasses", "glucose syrup", "zucker", "honig", "melasse", "zucchero", "zuccheri", "miele", "melassa"]
    private static let petAdditives: [(name: String, terms: [String])] = [
        ("Colorants", ["colorants", "colorant", "corantes", "corante", "colorantes", "colorante", "colourants", "colours", "colors", "farbstoffe", "farbstoff", "coloranti"]),
        ("BHA ou BHT", ["bha", "bht", "e320", "e321"]), ("Éthoxyquine", ["ethoxyquine", "ethoxyquin", "e324"]),
        ("Conservateurs", ["conservateurs", "conservateur", "conservantes", "conservante", "preservatives", "konservierungsmittel", "konservierungsstoffe", "conservanti"]),
        ("Arômes", ["aromes artificiels", "aromatizantes", "artificial flavours", "aromastoffe"]),
    ]

    static func otherAnimal(_ p: CatalogProduct, _ animal: String, _ id: PetLabel.Identity) -> Result {
        let who = identityComponent(id)
        guard let text = p.ingredientsText, text.filter(\.isLetter).count >= 3 else {
            return Result(outcome: .notEvaluated("Aliment pour \(animal) : il manque la composition. Photographie-la au dos du paquet."), method: otherAnimalMethod, components: [who], flags: [], missing: ["composition"])
        }
        let d = diet(animal), names = PetLabel.ingredients(text).map { PetLabel.fold($0.name) }
        let good = suited.first { $0.diet == d }!.terms
        let rank = names.prefix(5).firstIndex { hasTerm($0, good) }
        let vague = names.first.map { hasTerm($0, vaguePlants) } ?? false
        let base: Double = rank == 0 ? 40 : rank.map { $0 <= 2 } == true ? 26 : vague && d != .fish ? 16 : rank != nil ? 12 : 0
        let first = (names.first ?? "").prefix(50)
        let baseC = Component(name: "Premier ingrédient", points: base, max: 40, details: [
            rank == 0 ? "« \(first) » : adapté à cet animal" : rank != nil ? "« \(first) » en premier, un ingrédient adapté arrive ensuite" : "« \(first) » : pas la base de son alimentation",
        ])

        let a = p.petAnalysis
        let (value, what, steps): (Double?, String, [(Double, Double)]) = switch d {
        case .herbivore: (a?.fibre, "Fibres", [(18, 20), (14, 12), (0, 4)])
        case .fish: (a?.protein, "Protéines", [(40, 20), (30, 14), (0, 6)])
        case .seedEater: (a?.protein, "Protéines", [(12, 20), (9, 12), (0, 5)])
        }
        let valueC = Component(name: what, points: value.map { v in steps.first { v >= $0.0 }!.1 } ?? 10, max: 20, details: [value.map { "\(fmt($0)) %" } ?? "Non écrites : comptées à mi-points"])

        let all = PetLabel.fold(text + " " + (p.petFacts?.additivesText ?? ""))
        let clean = all.replacingOccurrences(of: #"(sans|sem|sin|without|no|ohne|senza)( [a-z]+){0,3} (colorants?|corantes?|colorantes?|colou?rs|farbstoffe?|coloranti|conservateurs?|conservantes?|preservatives|konservierungs[a-z]+|conservanti)"#, with: " ", options: .regularExpression)
        let bad = petAdditives.filter { hasTerm(clean, $0.terms) }
        let flags = bad.map { Flag(code: $0.name.lowercased(), name: $0.name, level: $0.name.hasPrefix("BHA") || $0.name.hasPrefix("Éth") ? .high : .moderate, reason: "Sans intérêt nutritif pour l'animal.") }
        let additivesC = Component(name: "Additifs", points: max(0, 20 - 8 * Double(bad.count)), max: 20, details: bad.isEmpty ? ["Aucun colorant ni conservateur cité"] : bad.map(\.name))

        let sweet = names.firstIndex { hasTerm($0, petSugars) }
        let sugarC = Component(name: "Sucre ajouté", points: sweet == nil ? 20 : sweet! <= 2 ? 0 : 8, max: 20, details: [sweet == nil ? "Aucun" : "« \(names[sweet!].prefix(40)) », en position \(sweet! + 1)"])
        let comps = [baseC, valueC, additivesC, sugarC]
        let total = Int(comps.reduce(0) { $0 + ($1.points ?? 0) }.rounded())
        return Result(outcome: .scored(min(100, total)), method: otherAnimalMethod, components: [who] + comps, flags: flags, missing: value == nil ? [what.lowercased()] : [],
                      confidence: .init(level: value == nil ? .low : .medium, reason: "Aliment pour \(animal) : composition déclarée seulement."), provisional: value == nil)
    }
}
