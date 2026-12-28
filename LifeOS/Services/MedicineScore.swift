import Foundation

/// Methode "Médicaments 1.0": la note porte sur les EXCIPIENTS seulement.
///   - additifs a surveiller, sur 60 (eleve -20, modere -8);
///   - excipients a effet notoire, sur 30 (-5 chacun): la liste europeenne de ceux qui
///     doivent etre signales sur la notice (allergies, intolerances, irritations);
///   - sodium par prise, sur 10.
/// Le principe actif, l'efficacite, la dose et les effets indesirables n'y entrent pas.
extension ProductScore {
    static let medicineMethod = "Médicaments (excipients)"
    static let medicineWarning = "Note des excipients seulement. Elle ne dit rien du principe actif, de l'efficacité, de la dose ni du danger. Ne change pas un traitement pour cette note."

    /// "Excellent" sur une boite de paracetamol se lirait comme "sans danger".
    static func medicineLabel(_ v: Int) -> String {
        switch v {
        case 75...: return "Excipients simples"
        case 50...: return "Quelques excipients à surveiller"
        case 25...: return "Excipients à surveiller"
        default: return "Beaucoup d'excipients à surveiller"
        }
    }

    enum MedicineUse { case any, oral, skin }

    /// Autres noms des additifs de `additiveTable` dans les textes officiels.
    static let medicineAdditiveNames: [(names: [String], code: String)] = [
        (["aspartam", "aspartame", "aspartamo", "aspartamum"], "e951"),
        (["butylhydroxyanisole", "butylhydroxyanisol"], "e320"),
        (["carmellose sodique", "carmellose", "carmelosa", "carmelosa sodica", "carmelose sodica", "carmellosum natricum"], "e466"),
        (["polysorbate 80", "polysorbate", "polisorbato 80", "polissorbato 80", "polysorbatum 80", "polysorbat 80"], "e433"),
        (["phosphate disodique", "phosphate monosodique", "phosphate trisodique", "hydrogenophosphate de sodium", "dihydrogenophosphate de sodium", "dinatrii phosphas", "natrii dihydrogenophosphas", "natrii phosphates", "fosfato de sodio", "fosfato dissodico"], "e339"),
        (["phosphate monopotassique", "phosphate dipotassique", "dihydrogenophosphate de potassium", "kalii dihydrogenophosphas", "dikalii phosphas"], "e340"),
        (["hydrogenophosphate de calcium", "phosphate de calcium", "phosphate dicalcique", "phosphate tricalcique", "phosphate monocalcique", "calcii hydrogenophosphas", "calcii phosphas", "fosfato de calcio", "hidrogenofosfato de calcio"], "e341"),
        (["carraghenane", "carragheenane", "carragenane", "carrageenanum", "carragenina", "carrageenan"], "e407"),
        (["dioxyde de titane", "titanii dioxidum", "dioxido de titanio", "titanium dioxide", "titandioksid", "titandioxid", "titanio diossido"], "e171"),
        (["jaune orange"], "e110"),
        (["rouge cochenille", "ponceau"], "e124"),
    ]

    /// Excipients a effet notoire (annexe de la ligne directrice europeenne « Excipients »,
    /// EMA/CHMP/302620/2017), avec la raison en clair.
    static let notableExcipients: [(name: String, terms: [String], use: MedicineUse, reason: String)] = [
        ("Lactose", ["lactose", "lactosa", "lactosum", "lactosum monohydricum", "lattosio", "laktose", "laktosmonohydrat", "laktosa", "laktoza"], .oral, "À éviter en cas d'intolérance au galactose ou de déficit en lactase."),
        ("Saccharose", ["saccharose", "sucre inverti", "sucrose", "sacarosa", "sacarose", "saccharum", "saccarosio", "sukrose", "sackaros", "sacharosa", "sacharoza"], .oral, "Sucre : à compter en cas de diabète, à éviter en cas d'intolérance au fructose."),
        ("Glucose", ["glucose", "maltodextrine", "dextrose", "glucosa", "maltodextrin", "corn syrup", "glicose", "glucosum", "glucosio", "maltodextrinum", "glukose", "glukoza"], .oral, "Sucre : à compter en cas de diabète."),
        ("Fructose", ["fructose", "fructosa", "frutose", "fructosum", "fruttosio", "fruktose"], .oral, "À éviter en cas d'intolérance au fructose."),
        ("Sorbitol", ["sorbitol", "e420", "sorbitolum", "sorbitolo"], .any, "Peut gêner l'intestin ; à éviter en cas d'intolérance au fructose."),
        ("Maltitol ou isomalt", ["maltitol", "isomalt", "lactitol", "e953", "e965", "maltitol solution", "isomaltosa", "maltitolum", "isomaltum", "maltitolo"], .oral, "Peut avoir un effet laxatif léger."),
        ("Parabènes", ["parahydroxybenzoate", "parahydroxybenzoates", "e214", "e216", "e218", "e219", "methylparaben", "propylparaben", "parahidroxibenzoato", "parahidroxibenzoatos", "parahydroxybenzoas", "paraidrossibenzoato", "parahydroxybenzoat"], .any, "Peut provoquer des réactions allergiques, parfois retardées."),
        ("Benzoates", ["acide benzoique", "benzoate de sodium", "benzoate de potassium", "benzoate de benzyle", "e210", "e211", "e212", "sodium benzoate", "benzoic acid", "benzoato de sodio", "acido benzoico", "natrii benzoas", "acidum benzoicum", "sodio benzoato", "natriumbenzoat", "natriumbenzoaat"], .any, "Peut irriter la peau et les yeux ; jaunisse possible chez le nouveau-né."),
        ("Alcool benzylique", ["alcool benzylique", "e1519", "benzyl alcohol", "alcohol bencilico", "alcool benzilico", "alcohol benzylicus", "benzylalkohol", "benzylalcohol"], .any, "Peut provoquer des allergies ; déconseillé chez le jeune enfant."),
        ("Propylène glycol", ["propylene glycol", "propyleneglycol", "e1520", "propilenglicol", "propilenoglicol", "propylenglycolum", "propylenglykol", "glicole propilenico"], .any, "Peut irriter la peau ; prudence chez le jeune enfant."),
        ("Alcool (éthanol)", ["ethanol", "alcool ethylique", "alcohol", "ethyl alcohol", "etanol", "ethanolum", "etanolo"], .any, "Contient de l'alcool : la quantité est écrite sur la notice."),
        ("Sulfites", ["metabisulfite", "metabisulfite de sodium", "sulfite de sodium", "bisulfite de sodium", "anhydride sulfureux", "e220", "e221", "e222", "e223", "e224", "metabisulfito", "sodium metabisulfite", "sulfito", "metabissulfito", "natrii metabisulfis", "natrii sulfis", "natriummetabisulfit", "metabisolfito"], .any,
         "Peut provoquer des réactions allergiques et une gêne respiratoire."),
        ("Amidon de blé (gluten)", ["amidon de ble", "wheat starch", "almidon de trigo", "amido de trigo", "tritici amylum", "hvetestivelse", "amido di frumento"], .oral, "Contient des traces de gluten : à éviter en cas d'allergie au blé."),
        ("Soja ou arachide", ["huile de soja", "lecithine de soja", "huile d'arachide", "soja", "soy", "soybean", "soybean oil", "soy lecithin", "peanut oil", "aceite de soja", "cacahuete", "oleo de soja", "sojae oleum", "lecithinum ex soja", "arachidis oleum", "sojaolje", "olio di soia"], .any, "À éviter en cas d'allergie au soja ou à l'arachide."),
        ("Huile de ricin", ["huile de ricin", "ricinoleate de macrogolglycerol", "macrogolglycerol ricinoleate", "castor oil", "aceite de ricino", "oleo de ricino", "ricini oleum", "macrogolglyceroli ricinoleas", "macrogolglyceroli hydroxystearas"], .any, "Peut gêner l'estomac ou provoquer une allergie."),
        ("Chlorure de benzalkonium", ["chlorure de benzalkonium", "benzalkonium", "benzalkonium chloride", "cloruro de benzalconio", "cloreto de benzalconio", "benzalkonii chloridum", "benzalkoniumklorid", "benzalconio cloruro"], .any, "Peut irriter les yeux, le nez ou la peau."),
        ("BHT", ["butylhydroxytoluene", "e321", "butylated hydroxytoluene", "butilhidroxitolueno", "butylhydroxytoluenum"], .skin, "Peut irriter la peau."),
        ("Alcool cétylique ou stéarylique", ["alcool cetylique", "alcool stearylique", "alcool cetostearylique", "cetyl alcohol", "stearyl alcohol", "cetostearyl alcohol", "alcohol cetilico", "alcohol estearilico", "alcool cetilico", "alcool estearilico", "alcohol cetylicus", "alcohol stearylicus", "alcohol cetylicus et stearylicus"], .skin, "Peut provoquer une réaction de la peau."),
        ("Laurilsulfate de sodium", ["laurilsulfate de sodium", "laurylsulfate de sodium", "sodium lauryl sulfate", "laurilsulfato de sodio", "natrii laurilsulfas", "sodio laurilsolfato"], .skin, "Peut irriter la peau."),
        ("Graisse de laine", ["lanoline", "graisse de laine", "lanolin", "lanolina", "adeps lanae"], .skin, "Peut provoquer une réaction de la peau."),
        ("Parfum", ["parfum", "limonene", "linalol", "citronellol", "geraniol", "fragrance", "perfume"], .skin, "Contient des parfums pouvant provoquer une allergie."),
    ]

    static func medicine(_ p: CatalogProduct) -> Result {
        let facts = p.medicine
        if p.ingredientsText == nil, let facts, facts.homeopathic, facts.form.contains("granules") {
            // La base ne publie pas ces listes; des granules sont du sucre impregne.
            var q = p
            q.ingredientsText = "Saccharose, lactose"
            let r = medicine(q)
            return Result(outcome: r.outcome, method: r.method, components: r.components, flags: r.flags, missing: ["liste des excipients"],
                          confidence: .init(level: .low, reason: "Estimée : la base ne donne pas la liste. Calcul sur la composition habituelle des granules (saccharose et lactose)."),
                          provisional: true, estimated: true)
        }
        guard let raw = p.ingredientsText else {
            let why = "La base officielle ne donne pas la liste des excipients. Photographie « les autres composants » sur la notice pour obtenir la note."
            return Result(outcome: .notEvaluated(why), method: medicineMethod, components: [], flags: [], missing: ["liste des excipients"])
        }
        let text = PetLabel.fold(raw)
        // "Polyvinyl alcohol", "cetyl alcohol"... ne sont pas de l'alcool.
        let ethanolText = text.replacingOccurrences(of: #"(polyvinyl|cetyl|stearyl|cetostearyl|benzyl|lanolin|isopropyl) alcohol|alcohol (polivinilico|cetilico|estearilico|bencilico|isopropilico|cetoestearilico)"#,
                                                    with: " ", options: .regularExpression)
        // Voie inconnue (fiche d'une autre base): tout est regarde.
        let oral = facts?.isOral ?? true, skin = facts?.isOnSkin ?? true

        var codes = Set(additives(inText: raw).map { CatalogProduct.plain($0) })
        codes.formUnion(p.additives.map { CatalogProduct.plain($0).replacingOccurrences(of: " ", with: "") })
        for a in medicineAdditiveNames where hasTerm(text, a.names) { codes.insert(a.code) }
        // Phosphates et emulsifiants sont notes pour ce qu'ils font dans l'intestin.
        if !oral { codes.subtract(["e338", "e339", "e340", "e341", "e450", "e451", "e452", "e407", "e433", "e466", "e951"]) }
        var watched: [Flag] = codes.sorted().compactMap { c in
            guard let (name, level, reason) = additiveTable[c] else { return nil }
            return Flag(code: c.uppercased(), name: name, level: level,
                        reason: c == "e171" ? "Interdit dans les aliments de l'UE depuis 2022, encore autorisé dans les médicaments." : reason)
        }
        let high = watched.filter { $0.level == .high }.count, moderate = watched.count - high
        let additivePts = max(0, 60 - 20 * high - 8 * moderate)

        let notable = notableExcipients.filter { e in
            (e.use == .any || (e.use == .oral && oral) || (e.use == .skin && skin)) && hasTerm(e.terms.contains("ethanol") ? ethanolText : text, e.terms)
        }
        let notablePts = max(0, 30 - 5 * notable.count)
        watched += notable.map { Flag(code: $0.name.lowercased(), name: $0.name, level: .sensitivity, reason: $0.reason) }

        let sodium = sodiumPart(facts, text: text)
        let total = additivePts + notablePts + sodium.points
        let comps = [
            Component(name: "Additifs à surveiller", points: Double(additivePts), max: 60,
                      details: high + moderate == 0 ? ["Aucun de notre liste"] : watched.prefix(high + moderate).map { "\($0.code) \($0.name) (\($0.level.rawValue))" }),
            Component(name: "Excipients à effet notoire", points: Double(notablePts), max: 30,
                      details: notable.isEmpty ? ["Aucun trouvé"] : [notable.map(\.name).joined(separator: ", ")]),
            Component(name: "Sodium", points: Double(sodium.points), max: 10, details: [sodium.detail]),
        ]
        // Liste venue d'une photo ou d'une autre base que l'officielle: provisoire.
        let official = p.source == .medicine && p.localNote == nil
        return Result(outcome: .scored(total), method: medicineMethod, components: comps, flags: watched, missing: [],
                      confidence: .init(level: official ? .high : .low,
                                        reason: official ? "liste officielle des excipients." : "liste d'excipients non officielle, à vérifier sur la notice."),
                      provisional: !official)
    }

    /// Repere europeen: "sans sodium" sous 23 mg par prise. L'OMS conseille 2 g par jour.
    private static func sodiumPart(_ f: MedicineFacts?, text: String) -> (points: Int, detail: String) {
        if let f, !f.isOral { return (10, "Pas avalé : le sodium ne compte pas") }
        guard let mg = f?.sodiumMg else {
            let fizzy = f.map { PetLabel.fold($0.form).contains("effervescent") } ?? false
            if fizzy || hasTerm(text, ["bicarbonate de sodium", "carbonate de sodium"]) { return (0, "Quantité non écrite, mais la formule en contient beaucoup") }
            return (5, "Quantité non écrite : comptée à mi-points")
        }
        let share = "soit \(Int((mg / 20).rounded())) % du maximum conseillé par jour (OMS, 2 g)"
        switch mg {
        case ..<23: return (10, mg == 0 ? "Moins de 23 mg par prise : « sans sodium »" : "\(fmt(mg)) mg par prise : « sans sodium »")
        case ..<100: return (6, "\(fmt(mg)) mg par prise, \(share)")
        case ..<200: return (3, "\(fmt(mg)) mg par prise, \(share)")
        default: return (0, "\(fmt(mg)) mg par prise, \(share)")
        }
    }
}
