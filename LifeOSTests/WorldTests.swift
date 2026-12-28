import XCTest
@testable import LifeOS

/// "Voyager partout dans le monde, et peu importe ce que je scanne, tout est noté."
final class WorldTests: XCTestCase {

    override func setUp() {
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [StubURLProtocol.self]
        ProductCatalog.session = URLSession(configuration: c)
        WorldFood.current = .empty
        CosmeticIndex.current = .empty
        StubURLProtocol.routes = []; StubURLProtocol.failWith = nil; StubURLProtocol.requested = []
        ProductCache.directory = FileManager.default.temporaryDirectory.appendingPathComponent("world-\(UUID())")
    }
    override func tearDown() { WorldFood.current = .shared; ProductCache.clear(); CosmeticIndex.current = .shared }

    // MARK: Etiquettes

    /// Etats-Unis: tout est par portion, le sel est du sodium en mg.
    func testAmericanLabelIsConvertedTo100Grams() {
        let v = NutritionLabelParser.parse("Nutrition Facts\n8 servings per container\nServing size 2/3 cup (55g)\nCalories 230\nCalories from Fat 72\nTotal Fat 8g 10%\nSaturated Fat 1g 5%\nTrans Fat 0g\nSodium 160mg 7%\nTotal Carbohydrate 37g 13%\nDietary Fiber 4g 14%\nTotal Sugars 12g\nIncludes 10g Added Sugars 20%\nProtein 3g")
        XCTAssertEqual(v.kcal, 418)
        XCTAssertEqual(v.fat!, 14.55, accuracy: 0.01)
        XCTAssertEqual(v.saturatedFat!, 1.82, accuracy: 0.01)
        XCTAssertEqual(v.sugars!, 21.82, accuracy: 0.01)
        XCTAssertEqual(v.salt!, 0.73, accuracy: 0.01)
        XCTAssertEqual(v.proteins!, 5.45, accuracy: 0.01)
    }

    func testJapaneseLabelPerBag() {
        let v = NutritionLabelParser.parse("栄養成分表示 1袋(60g)当たり\nエネルギー 336kcal\nたんぱく質 3.1g\n脂質 21.1g\n炭水化物 32.8g\n食塩相当量 0.5g")
        XCTAssertEqual(v.kcal, 560)
        XCTAssertEqual(v.fat!, 35.17, accuracy: 0.01)
        XCTAssertEqual(v.salt!, 0.83, accuracy: 0.01)
    }

    func testChineseLabelInKilojoulesAndSodium() {
        let v = NutritionLabelParser.parse("营养成分表\n项目 每100克(g) NRV%\n能量 2092千焦(kJ) 25%\n蛋白质 6.0克(g) 10%\n脂肪 25.0克(g) 42%\n饱和脂肪 12.0克(g) 60%\n碳水化合物 62.0克(g) 21%\n糖 30.5克(g)\n钠 400毫克(mg) 20%")
        XCTAssertEqual([v.kcal, v.proteins, v.fat, v.saturatedFat, v.carbohydrates, v.sugars, v.salt], [500, 6, 25, 12, 62, 30.5, 1])
    }

    func testOtherAlphabets() {
        let ko = NutritionLabelParser.parse("영양정보 100 g당\n열량 500 kcal\n나트륨 600 mg\n탄수화물 60 g\n당류 5 g\n지방 27 g\n포화지방 8 g\n단백질 6 g")
        XCTAssertEqual([ko.kcal, ko.salt, ko.sugars, ko.fat, ko.saturatedFat], [500, 1.5, 5, 27, 8])
        let ru = NutritionLabelParser.parse("Пищевая ценность в 100 г\nбелки 3,2 г\nжиры 2,5 г\nв том числе насыщенные 1,6 г\nуглеводы 4,7 г\nсахар 4,7 г\nсоль 0,1 г\nэнергетическая ценность 54 ккал")
        XCTAssertEqual([ru.proteins, ru.fat, ru.saturatedFat, ru.sugars, ru.salt, ru.kcal], [3.2, 2.5, 1.6, 4.7, 0.1, 54])
        let ar = NutritionLabelParser.parse("القيمة الغذائية لكل ١٠٠ غ\nطاقة ٢٥٠ kcal\nدهون ١٠ غ\nمشبعة ٤ غ\nسكر ١٢ غ\nملح ٠٫٥ غ")
        XCTAssertEqual([ar.kcal, ar.fat, ar.saturatedFat, ar.sugars, ar.salt], [250, 10, 4, 12, 0.5])
    }

    /// Une portion sans poids ne se compare a rien: pas de fausse valeur.
    func testPortionWithoutWeightGivesNothing() {
        XCTAssertTrue(NutritionLabelParser.parse("Per serving\nCalories 230\nTotal Fat 8g\nSodium 160mg").isEmpty)
    }

    func testAdditivesWrittenAbroad() {
        XCTAssertEqual(ProductScore.additives(inText: "豚肉、食塩、調味料、亜硝酸Na、カラギナン"), ["en:e250", "en:e407"])
        XCTAssertEqual(ProductScore.additives(inText: "Pork, water, salt, sodium nitrite, Red 40, Yellow 5"), ["en:e102", "en:e129", "en:e250"])
        XCTAssertEqual(ProductScore.additives(inText: "carne de cerdo, sal, nitrito de sodio"), ["en:e250"])
        XCTAssertTrue(ProductScore.additives(inText: "Wheat flour, sugar, sea salt").isEmpty)
    }

    func testIngredientListsAbroad() {
        XCTAssertEqual(LabelText.ingredients("名称 ポテトチップス\n原材料名 じゃがいも、植物油、食塩\n内容量 60g"), "じゃがいも、植物油、食塩")
        XCTAssertEqual(LabelText.ingredients("配料:小麦粉,白砂糖,植物油\n保质期 12个月"), "小麦粉,白砂糖,植物油")
    }

    func testReadingLanguageFollowsTheBarcode() {
        XCTAssertEqual(WorldLabels.ocrLanguages(barcode: "4901330574406").first, "ja-JP")
        XCTAssertEqual(WorldLabels.ocrLanguages(barcode: "6901234567892").first, "zh-Hans")
        XCTAssertEqual(WorldLabels.ocrLanguages(barcode: "3017620422003").first, "fr-FR")
        XCTAssertEqual(WorldLabels.ocrLanguages(barcode: "3017620422003", lang: "ja").first, "ja-JP")
    }

    private func photo(_ lines: [String]) -> PackagePhoto {
        let ctx = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        return PackagePhoto(image: ctx.makeImage()!, pieces: lines.enumerated().map { ($0.element, CGRect(x: 0, y: 0.95 - Double($0.offset) * 0.05, width: 0.5, height: 0.02)) })
    }

    func testAIPortionValuesAreConverted() async {
        let r = await PackageReader.read([photo(["Serving size 1 bar (40g)", "Calories 200", "Saturated Fat 4g", "Sodium 80mg", "Sugars 16g"])], useAppleIntelligence: false) { _, _ in
            (#"{"name":"","kind":"food","kcal":200,"sugars":16,"saturatedFat":4,"sodium_mg":80,"basis":40}"#, "Test")
        }
        XCTAssertEqual([r.nutriments?.energyKcal, r.nutriments?.sugars, r.nutriments?.saturatedFat, r.nutriments?.salt], [500, 40, 10, 0.5])
    }

    /// Vu sur de vrais emballages: sodium range dans "sel", zeros inventes, kJ chinois.
    func testTypicalAIMistakesAreCaught() async {
        func read(_ lines: [String], _ json: String) async -> CatalogProduct.Nutriments? {
            await PackageReader.read([photo(lines)], useAppleIntelligence: false) { _, _ in (json, "Test") }.nutriments
        }
        let us = await read(["Serving size 100g", "Calories 214", "Saturated Fat 6.2g", "Sodium 67mg", "Protein 20g"], #"{"kcal":214,"saturatedFat":6.2,"salt":67,"sugars":0,"basis":100}"#)
        XCTAssertEqual(us?.salt, 0.17)
        XCTAssertNil(us?.sugars, "zéro inventé")
        let zero = await read(["Per 100 g", "Energy 40 kcal", "Sugars 0 g"], #"{"kcal":40,"sugars":0,"basis":100}"#)
        XCTAssertEqual(zero?.sugars, 0)
        let cn = await read(["项目 每100毫升", "能量 155千焦", "糖 9.1克"], #"{"kcal":155,"sugars":9.1,"basis":100}"#)
        XCTAssertEqual(cn?.energyKcal, 37)
    }

    func testBasis() {
        func b(_ s: String) -> Double? { WorldLabels.basis(WorldLabels.fold(s)) }
        XCTAssertEqual(b("30 g당 90 kcal"), 30)
        XCTAssertEqual(b("栄養成分表示(1食分40g当たり)"), 40)
        XCTAssertEqual(b("NET WT 100 g\nServing size 1 bar (25g)"), 25, "un poids net n'est pas une colonne")
        XCTAssertEqual(b("Par portion 30 g   Pour 100 g"), 100)
        XCTAssertEqual(b("Énergie 394 kcal"), 100)
    }

    // MARK: Toujours une note

    private func food(_ code: String, _ sugars: Double, name: String = "P") -> CatalogProduct {
        var p = CatalogProduct(barcode: code, source: .food, name: name)
        p.ingredientsText = "a"; p.nutriments = .init(energyKcal: 100, sugars: sugars, saturatedFat: 0.5, salt: 0.1)
        return p
    }

    func testMakerEstimateNeedsSimilarProducts() {
        XCTAssertNotNil(ProductEstimate.maker((1...6).map { food("\($0)", 4) }, key: "k"))
        XCTAssertNil(ProductEstimate.maker((1...4).map { food("\($0)", 4) }, key: "k"), "quatre ne suffisent pas")
        var mixed = (1...4).map { food("\($0)", 0) }
        for i in 5...8 { var p = food("\(i)", 60); p.nutriments.saturatedFat = 20; p.nutriments.energyKcal = 550; mixed.append(p) }
        XCTAssertNil(ProductEstimate.maker(mixed, key: "k"), "yaourt et chocolat : aucune moyenne honnête")
    }

    func testNamelessProductIsEstimatedFromItsMaker() async {
        let hits = (1...6).map { #"{"code":"45150000000\#($0)0","product_name":"T\#($0)","product_type":"food","ingredients_text":"tea","nutriments":{"energy-kcal_100g":10,"sugars_100g":2,"saturated-fat_100g":0,"salt_100g":0.01}}"# }
        StubURLProtocol.routes = [("search.openfoodfacts.org", 200, Data("{\"page_count\":1,\"hits\":[\(hits.joined(separator: ","))]}".utf8))]
        let p = CatalogProduct(barcode: "4515000000997", source: .food, name: CatalogProduct.unnamed)
        guard case .made(let e) = await ProductCompletion.estimate(p) else { return XCTFail() }
        XCTAssertEqual(e.basis, "même fabricant")
        XCTAssertEqual(e.key, ProductEstimate.key(p))
        let store = await ProductStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("s-\(UUID())"))
        await store.saveEstimate(e)
        let r = ProductScore.evaluate(await store.enriched(p))
        XCTAssertTrue(r.estimated)
    }

    /// Codes internes d'un magasin (poids variable): le debut ne dit rien du fabricant.
    func testStoreCodesHaveNoMaker() async {
        let list = await ProductCatalog.neighbours(barcode: "2012345678900")
        XCTAssertEqual(list?.count, 0)
        XCTAssertTrue(StubURLProtocol.requested.isEmpty)
    }

    func testRawFoodComesFromTheOfficialTable() async throws {
        let p = { () -> CatalogProduct in var p = CatalogProduct(barcode: "4099200000000", source: .food, name: "Kiwi"); p.categories = ["en:kiwis"]; return p }()
        let e = try XCTUnwrap(ProductEstimate.generic(p, key: "k"))
        XCTAssertGreaterThan(e.value, 60)
        XCTAssertTrue(e.basis.lowercased().contains("kiwi"))
    }

    func testAlcoholIsNeverAGoodScore() {
        func v(_ tag: String, _ name: String = "X", degree: Double? = nil) -> ProductScore.Result {
            var p = food("1", 0, name: name); p.categories = ["en:beverages", "en:alcoholic-beverages", tag]; p.alcohol = degree
            return ProductScore.evaluate(p)
        }
        XCTAssertEqual(v("en:beers", degree: 5).value, 20)
        XCTAssertEqual(v("en:wines").value, 13)
        XCTAssertTrue(v("en:wines").provisional)
        XCTAssertEqual(v("en:whiskies").value, 0)
        var free = food("1", 0, name: "Bière sans alcool 0,0%"); free.categories = ["en:beverages", "en:beers"]
        XCTAssertNotEqual(ProductScore.evaluate(free).method, "Alcool")
        var pate = food("1", 0, name: "Terrine au cognac"); pate.categories = ["en:terrines"]
        XCTAssertNotEqual(ProductScore.evaluate(pate).method, "Alcool")
    }

    // MARK: Medicaments

    func testSpanishBox() async {
        StubURLProtocol.routes = [
            ("rest/medicamento?cn=712729", 200, Data(#"{"nombre":"ASPIRINA C","labtitular":"Bayer","formaFarmaceutica":{"nombre":"COMPRIMIDO EFERVESCENTE"},"viasAdministracion":[{"nombre":"VÍA ORAL"}],"principiosActivos":[{"nombre":"ACETILSALICILICO ACIDO","cantidad":"400","unidad":"mg"}],"docs":[{"tipo":1,"urlHtml":"https://cima.aemps.es/ft.html"}]}"#.utf8)),
            ("ft.html", 200, Data("<li>6.1. Lista de excipientes</li><p>Este medicamento contiene 471 mg de sodio por dosis</p><h2>6.1. Lista de excipientes</h2><p>Sacarosa,</p><p>lactosa, dióxido de titanio.</p><h2>6.2. Incompatibilidades</h2>".utf8)),
        ]
        guard case .found(let p) = await ProductCatalog.product(barcode: "8470007127291") else { return XCTFail() }
        XCTAssertEqual(p.ingredientsText, "Sacarosa, lactosa, dióxido de titanio.")
        XCTAssertEqual(p.medicine?.sodiumMg, 471)
        XCTAssertEqual(ProductScore.evaluate(p).components.map(\.points), [40, 20, 0])
        XCTAssertEqual(p.countries, ["en:spain"])
    }

    func testAmericanBox() async {
        XCTAssertEqual(WorldMedicines.ndcForms("5058044909"), ["5058-0449-09", "50580-449-09", "50580-4490-9"])
        StubURLProtocol.routes = [
            ("api.fda.gov", 200, Data(#"{"results":[{"openfda":{"brand_name":["TYLENOL"],"manufacturer_name":["Kenvue"],"route":["ORAL"]},"active_ingredient":["Active ingredient (in each tablet) Acetaminophen 500 mg"],"inactive_ingredient":["Inactive ingredients FD&C red no. 40, polyvinyl alcohol, sucrose, titanium dioxide"]}]}"#.utf8)),
            ("search.openfoodfacts.org", 200, Data(#"{"page_count":0,"hits":[]}"#.utf8)),
        ]
        guard case .found(let p) = await ProductCatalog.product(barcode: "0350580449095") else { return XCTFail() }
        XCTAssertEqual(p.medicine?.actives, ["Acetaminophen 500 mg"])
        XCTAssertEqual(Set(ProductScore.evaluate(p).flags.map(\.name)), ["Rouge allura", "Dioxyde de titane", "Saccharose"])
    }
}

/// La base mondiale gardee dans l'app.
final class WorldFoodTests: XCTestCase {

    override func setUp() {
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [StubURLProtocol.self]
        ProductCatalog.session = URLSession(configuration: c)
        StubURLProtocol.routes = []; StubURLProtocol.requested = []
        StubURLProtocol.failWith = URLError(.notConnectedToInternet)
        ProductCache.directory = FileManager.default.temporaryDirectory.appendingPathComponent("wf-\(UUID())")
    }
    override func tearDown() { StubURLProtocol.failWith = nil; ProductCache.clear() }

    /// Avion, roaming coupe: la note est la, sans une seule requete.
    func testScanWithoutNetworkGivesAnExactScore() async {
        XCTAssertGreaterThan(WorldFood.shared.total, 1_000_000)
        guard case .found(let p) = await ProductCatalog.product(barcode: "3017620422003") else { return XCTFail() }
        XCTAssertTrue(p.name.contains("Nutella"))
        let r = ProductScore.evaluate(p)
        XCTAssertNotNil(r.value)
        XCTAssertFalse(r.provisional, "les additifs sont connus")
        XCTAssertLessThan(r.value!, 50)
        XCTAssertTrue(StubURLProtocol.requested.isEmpty)
    }

    func testShortRecordDoesNotAskForALabelPhoto() {
        let p = WorldFood.shared.product(barcode: "3017620422003")!
        XCTAssertNil(p.ingredientsText)
        XCTAssertTrue(ProductCompletion.wanted(p).isEmpty)
    }

    func testOfflineSearch() async {
        guard case .results(let items, _) = await ProductCatalog.search("nutella") else { return XCTFail() }
        XCTAssertGreaterThan(items.count, 10)
        XCTAssertTrue(WorldFood.shared.search("' OR 1=1 --", limit: 3, offset: 0).count <= 3)
        measure { _ = WorldFood.shared.search("yaourt nature", limit: 25, offset: 0) }
    }

    func testUnknownCodeIsUnknown() { XCTAssertNil(WorldFood.shared.product(barcode: "7612345000008")) }
}
