import Foundation

// MARK: - Etiquettes du monde entier
//
// Demande de Theo (27 dec. 2026): "voyager partout dans le monde et peu importe ce que je
// scanne, il y a déjà tout de noté". Une etiquette change de langue, d'alphabet, de chiffres
// et de BASE: 100 g en Europe et en Chine, la portion aux Etats-Unis et au Japon; le sel ici,
// le sodium ailleurs. Tout ce qui depend du pays est ici.

enum WorldLabels {

    // MARK: Pays du code-barres

    /// Langues a lire sur le paquet, d'apres le debut du code (pays qui a donne le code).
    /// Le latin suit toujours: beaucoup d'emballages sont bilingues.
    static func ocrLanguages(barcode: String, lang: String? = nil) -> [String] {
        let latin = ["fr-FR", "en-US", "pt-BR", "es-ES", "de-DE", "it-IT"]
        let own: [String]
        let digits = Barcode.normalize(barcode)?.canonical ?? barcode
        switch (lang, Int(digits.prefix(3)) ?? -1, digits.count == 13) {
        case ("ja", _, _), (_, 450...459, true), (_, 490...499, true): own = ["ja-JP"]
        case ("zh", _, _), (_, 690...699, true): own = ["zh-Hans"]
        case (_, 471, true), (_, 489, true): own = ["zh-Hant"]
        case ("ko", _, _), (_, 880, true): own = ["ko-KR"]
        case ("th", _, _), (_, 885, true): own = ["th-TH"]
        case ("vi", _, _), (_, 893, true): own = ["vi-VT"]
        case ("ru", _, _), (_, 460...469, true), (_, 481, true), (_, 487, true): own = ["ru-RU"]
        case ("uk", _, _), (_, 482, true): own = ["uk-UA"]
        case ("ar", _, _), (_, 608, true), (_, 621...625, true), (_, 627...629, true), (_, 611, true), (_, 613, true), (_, 619, true): own = ["ar-SA"]
        case ("tr", _, _), (_, 868...869, true): own = ["tr-TR"]
        case ("pl", _, _), (_, 590, true): own = ["pl-PL"]
        case ("id", _, _), (_, 899, true): own = ["id-ID"]
        case ("hi", _, _), (_, 890, true): own = ["en-US", "hi-IN"]
        case ("ro", _, _), (_, 594, true): own = ["ro-RO"]
        case ("cs", _, _), (_, 859, true): own = ["cs-CZ"]
        case ("nl", _, _), (_, 870...879, true): own = ["nl-NL"]
        case ("sv", _, _), (_, 730...739, true): own = ["sv-SE"]
        case ("da", _, _), (_, 570...579, true): own = ["da-DK"]
        case ("no", _, _), (_, 700...709, true): own = ["nb-NO"]
        case ("fi", _, _), (_, 640...649, true): own = ["fi-FI"]
        default: own = []
        }
        return own + latin.filter { !own.contains($0) }
    }

    // MARK: Texte

    /// Chiffres pleine chasse (Japon) et arabes ramenes a 0-9, puis minuscules sans accents.
    /// Les termes ci-dessous passent par la meme fonction: le pliage retire aussi les marques
    /// du japonais et du thai.
    static func fold(_ s: String) -> String {
        var out = String.UnicodeScalarView()
        for u in s.unicodeScalars {
            switch u.value {
            case 0xFF10...0xFF19: out.append(Unicode.Scalar(u.value - 0xFF10 + 48)!)
            case 0x0660...0x0669: out.append(Unicode.Scalar(u.value - 0x0660 + 48)!)
            case 0x06F0...0x06F9: out.append(Unicode.Scalar(u.value - 0x06F0 + 48)!)
            case 0x0E50...0x0E59: out.append(Unicode.Scalar(u.value - 0x0E50 + 48)!)
            case 0x0966...0x096F: out.append(Unicode.Scalar(u.value - 0x0966 + 48)!)
            case 0xFF0E, 0x066B: out.append(".")
            case 0xFF05, 0x066A: out.append("%")
            case 0xFF08: out.append("("); case 0xFF09: out.append(")")
            case 0xFF47: out.append("g"); case 0xFF1A: out.append(":")
            default: out.append(u)
            }
        }
        return String(out).lowercased().folding(options: .diacriticInsensitive, locale: Locale(identifier: "fr_FR"))
    }

    private static func any(_ words: [String], pattern: String = "") -> String {
        (words.map { NSRegularExpression.escapedPattern(for: fold($0)) } + (pattern.isEmpty ? [] : [pattern])).joined(separator: "|")
    }

    static let energy = any(["energ", "brennwert", "calories", "calorias", "calorie", "kalori", "エネルギー", "熱量", "热量", "能量", "열량", "พลังงาน", "سعرات", "طاقة", "энергетическ",
                             "калорийность", "wartosc energet", "nang luong"], pattern: "kcal|ккал|千卡")
    static let saturated = any(["satur", "gesattigt", "verzadigd", "飽和脂肪", "饱和脂肪", "포화지방", "ไขมันอิ่มตัว", "مشبعة", "насыщенн", "doymus", "nasycone", "lemak jenuh", "bao hoa", "mattat", "maettede",
                                "mettede", "tyydyttynytt", "nasycene"])
    static let sugar = any(["sucre", "sugar", "zucker", "azucar", "acucar", "zuccher", "suiker", "糖類", "糖分", "당류", "น้ำตาล", "سكر", "сахар", "seker", "cukry", "cukr", "gula",
                            "sockerarter", "sukkerarter", "sokereita", "zaharuri", "duong"], pattern: #"(?<![\p{L}])糖(?![\p{L}])"#)
    static let protein = any(["protei", "eiwei", "eiwit", "たんぱく質", "タンパク質", "蛋白质", "蛋白質", "단백질", "โปรตีน", "بروتين", "белк", "białko", "bialko", "bilkoviny", "chat dam"])
    static let fibre = any(["fibre", "fiber", "fibra", "ballaststoff", "vezel", "食物繊維", "膳食纤维", "식이섬유", "ใยอาหาร", "ألياف", "клетчатк", "пищевые волокна", "lif ", "blonnik", "błonnik", "serat", "kostfiber"])
    static let salt = any(["食塩相当量", "食盐", "соль", "ملح"], pattern: #"\b(sel|salt|salz|sal|sale|zout|tuz|sol|suola|sare|garam|sul)\b"#)
    static let sodium = any(["sodium", "sodio", "natrium", "natri", "ナトリウム", "钠", "鈉", "나트륨", "โซเดียม", "صوديوم", "натрий", "sodyum"])
    static let fat = any(["matieres grasses", "matiere grasse", "lipides", "grasas", "lipidos", "grassi", "脂質", "脂肪", "지방", "ไขมันทั้งหมด", "دهون", "жир", "tluszcz", "tłuszcz", "lemak total", "chat beo",
                          "gorduras totais", "rasva", "grasimi"], pattern: #"\b(fat|fett|vetten|yag|tuky|fedt)\b"#)
    static let carbs = any(["glucides", "carbohydrat", "kohlenhydrate", "hidratos", "carboidrat", "koolhydraten", "炭水化物", "碳水化合物", "탄수화물", "คาร์โบไฮเดรต", "كربوهيدرات", "углевод", "karbonhidrat",
                            "weglowodany", "węglowodany", "karbohidrat", "kolhydrat", "kulhydrat", "karbohydrat", "hiilihydraat", "sacharidy", "glucide"])
    /// Lignes qui citent un nutriment sans donner SA valeur.
    static let misleading = any(["calories from fat", "trans fat", "trans-fett", "反式脂肪", "트랜스지방", "ไขมันทรานส์", "grasas trans", "gorduras trans", "added sugar", "azucares anadidos", "acucares adicionados"])

    // MARK: Base du tableau

    static let gramUnit = #"(g|ml|gr|グラム|克|毫升|กรัม|ก\.|г|мл|غ|جم|مل|그램)"#

    /// Quantite a laquelle se rapportent les valeurs: 100, une portion en grammes, ou nil si
    /// l'etiquette parle de portion sans donner son poids (rien n'est alors calculable).
    static func basis(_ folded: String) -> Double? {
        let unit = fold(gramUnit)
        func has(_ p: String) -> Bool { folded.range(of: p, options: .regularExpression) != nil }
        func grams(_ p: String) -> Double? {
            folded.range(of: p, options: .regularExpression).flatMap { LabelText.numbers(String(folded[$0])).last }.flatMap { (2...1000).contains($0) ? $0 : nil }
        }
        // 1. "pour 100 g", "每100克". Un poids net de 100 g n'est pas une colonne.
        if has(#"(\b(pour|per|par|por|je|pro|voor|na|za|in|cada)|в|на|每|لكل|ต่อ|/)\s*100\s*"# + unit) { return 100 }
        // 2. "60g当たり", "30 g당".
        if let g = grams(#"[0-9]+(?:[.,][0-9]+)?\s*"# + unit + #"\s*\)?\s*("# + any(["当たり", "あたり", "当り", "당"]) + ")") { return g }
        // 3. "Serving size 2/3 cup (55g)".
        let words = any(["serving size", "per serving", "tamano de porcion", "tamano de la porcion", "por porcion", "porcion", "porcao", "portion", "takaran saji", "หนึ่งหน่วยบริโภค", "حجم الحصة", "الحصة",
                         "порция", "1회 제공량", "每份", "一食分", "servis", "khau phan"], pattern: #"1\s*(食|袋|本|個|枚|包|缶|杯|箱|回)"#)
        if let g = grams("(" + words + #")[^\n]*?[0-9]+(?:[.,][0-9]+)?\s*"# + unit + #"(?!\p{L})"#) { return g }
        if has(#"(?<![0-9])100\s*"# + unit) { return 100 }
        // Le Japon compte souvent par portion: sans quantite ecrite, 100 g serait un pari ("14 g de
        // graisses" pour une cuillere d'huile).
        return has(words) || folded.contains("calories") || has(any(["栄養成分", "エネルギー"])) ? nil : 100
    }

    /// Valeurs de l'etiquette ramenees a 100 g; le sodium (mg) devient du sel.
    static func per100(_ n: CatalogProduct.Nutriments, basis: Double, sodiumMg: Double?) -> CatalogProduct.Nutriments {
        let k = 100 / basis
        func r(_ v: Double?) -> Double? { v.map { k == 1 ? $0 : ($0 * k * 100).rounded() / 100 } }
        return .init(energyKcal: r(n.energyKcal).map { k == 1 ? $0 : $0.rounded() }, proteins: r(n.proteins), carbohydrates: r(n.carbohydrates), sugars: r(n.sugars), fat: r(n.fat),
                     saturatedFat: r(n.saturatedFat), fiber: r(n.fiber), salt: r(n.salt) ?? sodiumMg.map { ($0 * k * 2.5 / 1000 * 100).rounded() / 100 })
    }

    /// Un zero est la reponse d'une IA qui ne trouve rien: il faut le voir a cote du nutriment.
    static func zeroIsWritten(_ label: String, in folded: String) -> Bool {
        folded.range(of: "(" + label + #")[^\n1-9]*(?<![0-9.,])0([.,]0+)?(?![0-9.,])"#, options: .regularExpression) != nil
    }

    // MARK: Ingredients et additifs

    static let ingredientStarts = ["原材料名", "配料", "원재료명", "ส่วนประกอบ", "المكونات", "состав", "icindekiler", "skladniki", "składniki", "komposisi", "thanh phan", "ingredienser", "ainesosat",
                                   "slozeni", "osszetevok", "ingrediente"].map(fold)
    static let ingredientEnds = ["栄養成分", "营养成分", "營養", "영양", "ข้อมูลโภชนาการ", "القيمة الغذائية", "حقائق", "пищевая ценность", "besin degerleri", "wartosc odzywcza", "informasi nilai gizi",
                                 "内容量", "保存方法", "賞味期限", "保质期", "贮存", "净含量", "contains less than", "distributed by", "manufactured by", "best by", "contem gluten", "peso neto"].map(fold)

    /// Les additifs surveilles, comme ils sont ecrits ailleurs qu'en France.
    static let additiveNames: [(names: [String], code: String)] = [
        (["sodium nitrite", "nitrito de sodio", "nitrito sodico", "natriumnitrit", "nitrito di sodio", "亜硝酸na", "亜硝酸ナトリウム", "亚硝酸钠", "아질산나트륨", "нитрит натрия", "sodyum nitrit"], "e250"),
        (["sodium nitrate", "nitrato de sodio", "nitrato sodico", "natriumnitrat", "(?<!亜)硝酸na", "(?<!亚)硝酸钠", "нитрат натрия"], "e251"),
        (["potassium nitrate", "nitrato potasico", "nitrato de potasio", "kaliumnitrat", "(?<!亜)硝酸k"], "e252"),
        (["titanium dioxide", "dioxido de titanio", "titandioxid", "biossido di titanio", "二酸化チタン", "酸化チタン", "二氧化钛", "이산화티타늄", "диоксид титана"], "e171"),
        (["butylated hydroxyanisole", "bha", "butilhidroxianisol"], "e320"),
        (["aspartame", "aspartamo", "aspartam", "アスパルテーム", "阿斯巴甜", "아스파탐", "аспартам"], "e951"),
        (["tartrazine", "tartrazina", "yellow 5", "yellow no. 5", "黄色4号", "黄4", "柠檬黄", "황색제4호", "тартразин"], "e102"),
        (["sunset yellow", "yellow 6", "yellow no. 6", "黄色5号", "黄5", "日落黄", "황색제5호"], "e110"),
        (["allura red", "red 40", "red no. 40", "rojo allura", "rojo 40", "赤色40号", "赤40", "诱惑红", "적색제40호"], "e129"),
        (["carrageenan", "carragenina", "carragena", "carrageen", "カラギナン", "カラギーナン", "卡拉胶", "카라기난", "каррагинан"], "e407"),
        (["polysorbate 80", "polisorbato 80"], "e433"),
        (["cellulose gum", "carboxymethylcellulose", "carboximetilcelulosa", "carboximetilcelulose"], "e466"),
        (["sodium acid pyrophosphate", "disodium diphosphate", "diphosphates", "diphosphate", "difosfatos", "pirofosfato", "ピロリン酸", "焦磷酸"], "e450"),
        (["sodium tripolyphosphate", "triphosphates", "trifosfatos", "三聚磷酸钠"], "e451"),
        (["sodium hexametaphosphate", "polyphosphates", "polifosfatos", "ポリリン酸"], "e452"),
        (["phosphoric acid", "acido fosforico", "phosphorsaure", "磷酸(?!\\p{L})", "인산"], "e338"),
        (["sodium phosphate", "disodium phosphate", "trisodium phosphate", "fosfato de sodio", "fosfato disodico", "natriumphosphat"], "e339"),
        (["calcium phosphate", "dicalcium phosphate", "tricalcium phosphate", "monocalcium phosphate", "fosfato de calcio", "fosfato tricalcico"], "e341"),
    ].map { ($0.0.map(fold), $0.1) }

    static func additives(in text: String) -> [String] {
        let t = fold(text)
        return additiveNames.filter { a in
            a.names.contains { n in
                // Un mot latin s'arrete a un bord de mot; le japonais et le chinois n'en ont pas.
                n.allSatisfy(\.isASCII) ? ProductScore.hasTerm(t, [n]) : t.range(of: n, options: .regularExpression) != nil
            }
        }.map(\.code)
    }
}
