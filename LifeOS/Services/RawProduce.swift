import Foundation

// MARK: - Fruit, legume ou noix sans etiquette, reconnu sur une photo
//
// Meme bareme que tous les aliments (methode de Yuka: Nutri-Score, additifs, bio), avec les vraies
// valeurs de la table Ciqual. Un fruit tres sucre perd donc des points (raisin sous fraise), sans
// regle speciale. Rien n'est devine: un nom absent de la table ne donne pas de fiche.

enum RawProduce {
    struct Item: Equatable {
        enum Group: Equatable { case fruit, vegetable, nut }
        let name: String
        /// Aliment de la table Ciqual.
        let ciqual: Int
        let group: Group
        /// Etiquettes de Vision (reconnaissance sur l'appareil) et noms courants en plusieurs langues.
        let words: [String]
    }

    static let items: [Item] = [
        .init(name: "Pomme", ciqual: 13620, group: .fruit, words: ["apple", "maca", "manzana", "apfel", "mela"]),
        .init(name: "Banane", ciqual: 13005, group: .fruit, words: ["banana", "platano", "banane"]),
        .init(name: "Poire", ciqual: 13189, group: .fruit, words: ["pear", "pera", "birne"]),
        .init(name: "Orange", ciqual: 13034, group: .fruit, words: ["oranges", "orange", "laranja", "naranja", "arancia"]),
        .init(name: "Mandarine", ciqual: 13024, group: .fruit, words: ["mandarine", "clementine", "tangerine", "tangerina", "mandarina"]),
        .init(name: "Citron", ciqual: 13009, group: .fruit, words: ["lemon", "limao siciliano", "zitrone", "limone"]),
        .init(name: "Citron vert", ciqual: 13067, group: .fruit, words: ["lime", "limao", "lima", "limette"]),
        .init(name: "Pamplemousse", ciqual: 13040, group: .fruit, words: ["grapefruit", "pomelo", "toranja"]),
        .init(name: "Fraise", ciqual: 13014, group: .fruit, words: ["strawberry", "morango", "fresa", "erdbeere", "fragola"]),
        .init(name: "Framboise", ciqual: 13015, group: .fruit, words: ["raspberry", "framboesa", "frambuesa", "himbeere"]),
        .init(name: "Myrtille", ciqual: 13028, group: .fruit, words: ["blueberry", "mirtilo", "arandano", "heidelbeere"]),
        .init(name: "Mûre", ciqual: 13029, group: .fruit, words: ["blackberry", "amora", "mora", "brombeere"]),
        .init(name: "Groseille", ciqual: 13019, group: .fruit, words: ["currant", "redcurrant", "groselha"]),
        .init(name: "Cerise", ciqual: 13008, group: .fruit, words: ["cherry", "cereja", "cereza", "kirsche", "ciliegia"]),
        .init(name: "Abricot", ciqual: 13000, group: .fruit, words: ["apricot", "damasco", "albaricoque", "aprikose"]),
        .init(name: "Pêche", ciqual: 13195, group: .fruit, words: ["peach", "pessego", "melocoton", "pfirsich", "pesca"]),
        .init(name: "Nectarine", ciqual: 13148, group: .fruit, words: ["nectarine", "nectarina", "brugnon"]),
        .init(name: "Prune", ciqual: 13041, group: .fruit, words: ["plum", "ameixa", "ciruela", "pflaume"]),
        .init(name: "Mirabelle", ciqual: 13027, group: .fruit, words: ["mirabelle"]),
        .init(name: "Raisin", ciqual: 13044, group: .fruit, words: ["grape", "grapes", "uva", "uvas", "traube", "trauben"]),
        .init(name: "Figue", ciqual: 13012, group: .fruit, words: ["fig", "figo", "higo", "feige"]),
        .init(name: "Kiwi", ciqual: 13021, group: .fruit, words: ["kiwi"]),
        .init(name: "Mangue", ciqual: 13025, group: .fruit, words: ["mango", "manga"]),
        .init(name: "Ananas", ciqual: 13002, group: .fruit, words: ["pineapple", "abacaxi", "pina", "ananas"]),
        .init(name: "Papaye", ciqual: 13035, group: .fruit, words: ["papaya", "mamao"]),
        .init(name: "Melon", ciqual: 13026, group: .fruit, words: ["cantaloupe", "melon", "honeydew", "meloa", "melao"]),
        .init(name: "Pastèque", ciqual: 13036, group: .fruit, words: ["watermelon", "melancia", "sandia", "wassermelone", "anguria"]),
        .init(name: "Grenade", ciqual: 13018, group: .fruit, words: ["pomegranate", "roma", "granada", "granatapfel"]),
        .init(name: "Litchi", ciqual: 13023, group: .fruit, words: ["lychee", "lichia", "litchi"]),
        .init(name: "Fruit de la passion", ciqual: 13016, group: .fruit, words: ["passionfruit", "passion fruit", "maracuja", "maracudja"]),
        .init(name: "Kaki", ciqual: 13066, group: .fruit, words: ["persimmon", "diospiro", "caqui", "kaki"]),
        .init(name: "Avocat", ciqual: 13004, group: .fruit, words: ["avocado", "abacate", "aguacate", "avocat"]),
        .init(name: "Tomate", ciqual: 20047, group: .vegetable, words: ["tomato", "tomate", "pomodoro"]),
        .init(name: "Tomate cerise", ciqual: 20172, group: .vegetable, words: ["cherry tomato", "tomate cherry", "tomate cereja"]),
        .init(name: "Carotte", ciqual: 20009, group: .vegetable, words: ["carrot", "cenoura", "zanahoria", "karotte", "carota"]),
        .init(name: "Concombre", ciqual: 20019, group: .vegetable, words: ["cucumber", "pepino", "gurke", "cetriolo"]),
        .init(name: "Courgette", ciqual: 20020, group: .vegetable, words: ["zucchini", "courgette", "curgete", "calabacin"]),
        .init(name: "Poivron", ciqual: 20087, group: .vegetable, words: ["bell pepper", "pepper veggie", "pimento", "pimiento", "paprika", "peperone"]),
        .init(name: "Chou-fleur", ciqual: 20016, group: .vegetable, words: ["cauliflower", "couve flor", "coliflor", "blumenkohl"]),
        .init(name: "Chou", ciqual: 20116, group: .vegetable, words: ["cabbage", "repolho", "couve", "kohl"]),
        .init(name: "Brocoli", ciqual: 20304, group: .vegetable, words: ["broccoli", "brocolos", "brocoli"]),
        .init(name: "Épinards", ciqual: 20270, group: .vegetable, words: ["spinach", "espinafre", "espinacas", "spinat"]),
        .init(name: "Salade", ciqual: 20123, group: .vegetable, words: ["lettuce", "alface", "lechuga", "kopfsalat", "laitue", "batavia"]),
        .init(name: "Oignon", ciqual: 20239, group: .vegetable, words: ["onion", "cebola", "cebolla", "zwiebel", "cipolla"]),
        .init(name: "Ail", ciqual: 11000, group: .vegetable, words: ["garlic", "alho", "ajo", "knoblauch", "aglio"]),
        .init(name: "Échalote", ciqual: 20097, group: .vegetable, words: ["shallot", "chalota"]),
        .init(name: "Gingembre", ciqual: 11074, group: .vegetable, words: ["ginger", "gengibre", "jengibre", "ingwer"]),
        .init(name: "Champignon de Paris", ciqual: 20056, group: .vegetable, words: ["mushroom", "cogumelo", "champinon", "champignon"]),
        .init(name: "Pomme de terre", ciqual: 4008, group: .vegetable, words: ["potato", "batata", "patata", "kartoffel"]),
        .init(name: "Patate douce", ciqual: 4101, group: .vegetable, words: ["sweet potato", "batata doce", "boniato", "susskartoffel"]),
        .init(name: "Céleri", ciqual: 20023, group: .vegetable, words: ["celery", "aipo", "apio", "sellerie"]),
        .init(name: "Poireau", ciqual: 20039, group: .vegetable, words: ["leek", "alho frances", "puerro", "lauch"]),
        .init(name: "Radis", ciqual: 20045, group: .vegetable, words: ["radish", "rabanete", "rabano", "radieschen"]),
        .init(name: "Haricots verts", ciqual: 20070, group: .vegetable, words: ["green beans", "feijao verde", "judias verdes", "haricot vert"]),
        .init(name: "Fenouil", ciqual: 20028, group: .vegetable, words: ["fennel", "funcho", "hinojo"]),
        .init(name: "Endive", ciqual: 20026, group: .vegetable, words: ["endive", "chicory", "endivia"]),
        .init(name: "Panais", ciqual: 20181, group: .vegetable, words: ["parsnip", "pastinaga"]),
        .init(name: "Betterave", ciqual: 20003, group: .vegetable, words: ["beetroot", "beet", "beterraba", "remolacha"]),
        .init(name: "Maïs", ciqual: 9200, group: .vegetable, words: ["corn", "sweetcorn", "milho", "maiz"]),
        .init(name: "Manioc", ciqual: 54031, group: .vegetable, words: ["cassava", "mandioca", "yuca"]),
        .init(name: "Taro", ciqual: 53200, group: .vegetable, words: ["taro", "inhame"]),
        .init(name: "Noix de cajou", ciqual: 15055, group: .nut, words: ["cashew", "caju"]),
    ]

    /// Mots de table qui sont AUSSI autre chose sur une photo: jamais sur la seule foi de Vision.
    private static let byWord: [String: Item] = {
        var out: [String: Item] = [:]
        for i in items { for w in i.words + [PetLabel.fold(i.name)] where out[w] == nil { out[w] = i } }
        return out
    }()

    /// "bell_pepper", "Bananas", "Banane" -> l'aliment. Nil si le nom dit autre chose.
    static func find(_ raw: String?) -> Item? {
        guard let raw else { return nil }
        let t = PetLabel.fold(raw).replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ").trimmingCharacters(in: .whitespaces)
        if let hit = byWord[t] { return hit }
        for end in ["es", "s", "n", "x"] where t.hasSuffix(end) { if let hit = byWord[String(t.dropLast(end.count))] { return hit } }
        // "pomme golden", "red apple": le nom le plus long qui y est ecrit en entier.
        return byWord.keys.filter { $0.count >= 4 && ProductScore.hasTerm(t, [$0, $0 + "s"]) }.max { $0.count < $1.count }.flatMap { k in
            // Un jus, une compote ou un yaourt a la fraise ne sont pas des fraises.
            ProductScore.hasTerm(t, ["jus", "juice", "compote", "yaourt", "yogurt", "tarte", "pie", "cake", "gateau", "confiture", "jam", "glace", "ice cream", "sirop", "chips", "sauce", "soupe", "soup"]) ? nil : byWord[k]
        }
    }

    static func product(_ i: Item, photo: URL? = nil) -> CatalogProduct? {
        guard let f = GenericFoods.all.first(where: { $0.id == i.ciqual }) else { return nil }
        var p = CatalogProduct(barcode: "ciqual-\(i.ciqual)", source: .local, name: i.name)
        p.categories = [CatalogProduct.rawProduceTag, i.group == .fruit ? "en:fresh-fruits" : i.group == .vegetable ? "en:fresh-vegetables" : "en:nuts"]
        p.genericName = f.name
        p.ingredientsText = i.name
        p.nutriments = .init(energyKcal: f.kcal, proteins: f.protein, carbohydrates: f.carbs, sugars: f.sugars, fat: f.fat, saturatedFat: f.saturatedFat, fiber: f.fiber, salt: f.salt)
        p.imageURL = photo; p.imageSmallURL = photo
        p.localNote = "Reconnu sur ta photo. Valeurs moyennes de « \(f.name) » pour 100 g : \(GenericFoods.source)."
        return p
    }
}
