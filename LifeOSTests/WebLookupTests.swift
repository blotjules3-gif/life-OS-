import XCTest
@testable import LifeOS

/// "There's no way I find a product that has no rating": les sources hors d'Open Food Facts.
final class WebLookupTests: XCTestCase {

    override func setUp() {
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [StubURLProtocol.self]
        ProductCatalog.session = URLSession(configuration: c)
        ProductServer.session = ProductCatalog.session
        WorldFood.current = .empty; CosmeticIndex.current = .empty
        StubURLProtocol.routes = []; StubURLProtocol.failWith = nil; StubURLProtocol.requested = []
        ProductCache.directory = FileManager.default.temporaryDirectory.appendingPathComponent("web-\(UUID())")
    }
    override func tearDown() { WorldFood.current = .shared; CosmeticIndex.current = .shared; ProductCache.clear() }

    private func item(_ json: String) -> CatalogProduct? {
        (try? JSONDecoder().decode(OpenBarcodes.Item.self, from: Data(json.utf8))).flatMap { OpenBarcodes.product($0, code: "1") }
    }

    // MARK: Autre base

    func testAbsentEverywhereElseIsFoundInOpenBarcodes() async {
        StubURLProtocol.routes = [
            ("barcode.tn3w.dev/api/gtin/", 200, Data(#"{"gtin":"8052575091350","name":"Crème noisette","brand":"Nocciolata","ingredients":"sucre, noisettes","energy_kilocalories_per_100_grams":550,"sugars_grams_per_100_grams":50,"saturated_fat_grams_per_100_grams":6,"salt_grams_per_100_grams":0.1,"derived":{"category":{"id":"fb-2-7"}}}"#.utf8)),
            ("search.openfoodfacts.org", 200, Data(#"{"page_count":0,"hits":[]}"#.utf8)),
        ]
        guard case .found(let p) = await ProductCatalog.product(barcode: "8052575091350") else { return XCTFail() }
        let r = ProductScore.evaluate(p)
        XCTAssertNotNil(r.value); XCTAssertFalse(r.provisional)
        XCTAssertTrue(p.origin!.contains("barcode.tn3w.dev"), "la vraie source est citée")
    }

    /// Cette source est un plus: en panne, "absent" reste "absent".
    func testItsOutageNeverBlocksAScan() async {
        StubURLProtocol.routes = [("barcode.tn3w.dev", 503, Data()), ("search.openfoodfacts.org", 200, Data(#"{"page_count":0,"hits":[]}"#.utf8))]
        let r = await ProductCatalog.product(barcode: "8052575091350")
        XCTAssertEqual(r, .notFound)
    }

    func testShelfDecidesTheMethod() {
        func method(_ id: String?, _ name: String) -> String {
            item(#"{"name":"\#(name)"\#(id.map { #","derived":{"category":{"id":"\#($0)"}}"# } ?? "")}"#).map { ProductScore.evaluate($0).method } ?? "?"
        }
        XCTAssertEqual(method("fb-1-1", "Malbec 750"), "Alcool")
        XCTAssertEqual(method("fb-1-12-3", "Limonade"), "Boissons")
        XCTAssertEqual(method("hg-13-7", "LED T8"), "Objet")
        XCTAssertEqual(method("hg-10-6", "Skip"), "Produits ménagers")
        XCTAssertEqual(method(nil, "Jabón líquido para ropa Skip 500 ml"), "Produits ménagers")
        XCTAssertTrue(method(nil, "Гель для душа frosch").hasPrefix("Cosm"))
        XCTAssertEqual(method(nil, "Чипсы Lay's"), "Aliments")
    }

    // MARK: Meme produit, autre code

    private func known(_ code: String, _ name: String, _ brand: String?, sugars: Double = 50) -> CatalogProduct {
        var p = CatalogProduct(barcode: code, source: .food, name: name); p.brand = brand
        p.ingredientsText = "sucre"; p.nutriments = .init(energyKcal: 550, sugars: sugars, saturatedFat: 6, salt: 0.1)
        return p
    }
    private func empty(_ name: String, _ brand: String?) -> CatalogProduct { var p = CatalogProduct(barcode: "9", source: .food, name: name); p.brand = brand; return p }

    func testTwinIsTheSameProductInAnotherSize() {
        let list = [known("1", "Nocciolata Bianca bio 350 g", "Rigoni di Asiago"), known("2", "Nocciolata", "Rigoni di Asiago")]
        XCTAssertEqual(OpenBarcodes.twin(of: empty("Nocciolata bianca 250g", "Rigoni di Asiago"), among: list)?.barcode, "1")
    }

    func testALookalikeIsNotATwin() {
        let list = [known("1", "Yaourt nature", "Danone"), known("2", "Ciel", "The Coca-Cola Company", sugars: 0), known("3", "Chips lobster", "Lay's")]
        XCTAssertNil(OpenBarcodes.twin(of: empty("Yaourt nature", nil), among: list), "deux mots ne suffisent pas")
        XCTAssertNil(OpenBarcodes.twin(of: empty("Coca Cola 1L", "The Coca-Cola Company"), among: list), "même entreprise, autre produit")
        XCTAssertNil(OpenBarcodes.twin(of: empty("Chips lobster rippled", "Pringles"), among: list), "autre marque")
        var poor = known("4", "Nocciolata Bianca", "Rigoni"); poor.ingredientsText = nil
        XCTAssertNil(OpenBarcodes.twin(of: empty("Nocciolata Bianca", "Rigoni"), among: [poor]), "un jumeau incomplet n'apporte rien")
    }

    @MainActor func testTwinFillsTheHolesAndSaysSo() async {
        StubURLProtocol.routes = [
            ("barcode.tn3w.dev/api/gtin", 404, Data()), ("barcode.tn3w.dev/api/search", 200, Data(#"{"products":[]}"#.utf8)),
            ("search.openfoodfacts.org", 200, Data(#"{"page_count":1,"hits":[{"code":"111","product_name":"Nocciolata Bianca 350g","brands":["Rigoni"],"product_type":"food","ingredients_text":"sucre, noisettes","nutriments":{"energy-kcal_100g":550,"sugars_100g":50,"saturated-fat_100g":6,"salt_100g":0.1}}]}"#.utf8)),
        ]
        let store = ProductStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("s-\(UUID())"))
        let p = empty("Nocciolata Bianca 250g", "Rigoni")
        await ProductCompleter(store: store).complete(p)
        let full = store.enriched(p), r = ProductScore.evaluate(full)
        XCTAssertNotNil(r.value); XCTAssertFalse(r.estimated)
        XCTAssertEqual(r.confidence?.level, .medium)
        XCTAssertTrue(r.confidence!.reason.contains("111"), "l'écran dit d'où viennent les données")
        XCTAssertNil(p.ingredientsText, "la fiche d'origine n'est pas modifiée")
    }

    /// Un aliment nomme, sans aucun semblable, a quand meme une note, dite estimee.
    func testANamedFoodAlwaysGetsARating() async {
        StubURLProtocol.routes = [("search.openfoodfacts.org", 200, Data(#"{"page_count":0,"hits":[]}"#.utf8))]
        guard case .made(let e) = await ProductCompletion.estimate(empty("Zzyzx qwrtp", nil)) else { return XCTFail() }
        XCTAssertEqual(e.basis, "tous les aliments")
        let r = await ProductCompletion.estimate(empty(CatalogProduct.unnamed, nil))
        XCTAssertEqual(r, .impossible, "rien ne dit même que c'est un aliment")
    }

    /// Meme garantie pour un cosmetique, meme quand la base en ligne ne repond pas.
    func testANamedCosmeticAlwaysGetsARating() async {
        await CatalogBudget.shared.reset()
        guard case .made(let e) = await ProductCompletion.estimate(CatalogProduct(barcode: "9", source: .beauty, name: "Zzyzx qwrtp")) else { return XCTFail() }
        XCTAssertEqual(e.basis, "tous les cosmétiques")
    }

    @MainActor func testAnObjectIsSaidToBeAnObject() async {
        var p = CatalogProduct(barcode: "9", source: .product, name: "LED T8"); p.categories = [CatalogProduct.objectTag]
        let store = ProductStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("o-\(UUID())"))
        await ProductCompleter(store: store).complete(p)
        guard case .notApplicable = ProductScore.evaluate(store.enriched(p)).outcome else { return XCTFail() }
    }

    // MARK: Serveur

    private let curry = Data(#"{"code":"4514017011547","status":"partial","name":"宮崎黒毛和牛ビーフカレー","brand":"","kind":"food","category":"beef curry","ingredients":"野菜、豚脂、小麦粉","nutriments":{"kcal":85,"fat":4.88,"saturatedFat":null,"carbohydrates":9,"sugars":null,"salt":1.5,"proteins":1.56,"fiber":null},"source":"https://www.shop.jp/p/1"}"#.utf8)

    func testServerReplyFillsTheSheetAndGetsARating() async {
        StubURLProtocol.routes = [
            ("lifeos-products", 200, curry),
            ("search.openfoodfacts.org", 200, Data("{\"page_count\":1,\"hits\":[\((1...4).map { #"{"code":"2\#($0)","product_name":"Beef curry","product_type":"food","ingredients_text":"beef","nutriments":{"energy-kcal_100g":120,"sugars_100g":3,"saturated-fat_100g":2,"salt_100g":1}}"# }.joined(separator: ","))]}".utf8)),
        ]
        guard case .found(let r) = await ProductServer.find("4514017011547") else { return XCTFail() }
        XCTAssertEqual(r.page, "shop.jp")
        var d = PackageDraft(); d.genericName = r.category; d.apply(r.reading)
        var p = d.product(barcode: "4514017011547")
        XCTAssertEqual(p.nutriments.energyKcal, 85)
        guard case .made(let e) = await ProductCompletion.estimate(p) else { return XCTFail() }
        XCTAssertEqual(e.basis, "beef curry", "le nom japonais ne trouverait rien")
        p.estimate = e
        let s = ProductScore.evaluate(p)
        XCTAssertTrue(s.estimated); XCTAssertNotNil(s.value)
        XCTAssertTrue(s.confidence!.reason.contains("sucres"), "seuls les trous sont estimés")
    }

    func testServerLimitIsNotAnAbsence() async {
        StubURLProtocol.routes = [("lifeos-products", 503, Data())]
        guard case .unavailable = await ProductServer.find("4514017011547") else { return XCTFail() }
        StubURLProtocol.routes = [("lifeos-products", 200, Data(#"{"status":"nothing","name":null}"#.utf8))]
        let r = await ProductServer.find("4514017011547")
        XCTAssertEqual(r, .nothing)
    }

    /// Un code mal lu ne coute pas une recherche payee.
    func testABadCodeIsNeverSent() async {
        _ = await ProductServer.find("4514017011548")
        XCTAssertTrue(StubURLProtocol.requested.isEmpty)
    }

    func testVodkaFoundOnTheWebIsAlcohol() {
        var d = PackageDraft(); d.kind = .drink; d.name = "Zubrowka Biala"; d.genericName = "vodka"
        XCTAssertEqual(ProductScore.evaluate(d.product(barcode: "1")).method, "Alcool")
        d.name = "Limonade"; d.genericName = "lemonade"
        XCTAssertEqual(ProductScore.evaluate(d.product(barcode: "1")).method, "Boissons")
    }

    func testJapaneseNetCarbsAreNotSugars() {
        let r = PackageReader.checked(.init(name: "グラノーラ", nutriments: .init(energyKcal: 450, carbohydrates: 70.4, sugars: 63.4)), in: "グラノーラ 100gあたり エネルギー450kcal 炭水化物70.4g 糖質63.4g")
        XCTAssertEqual(r.nutriments?.energyKcal, 450); XCTAssertNil(r.nutriments?.sugars)
        XCTAssertTrue(NutritionLabelParser.parse("栄養成分表示\nエネルギー 126kcal\n脂質 14g").isEmpty, "portion inconnue")
    }

    // MARK: Recherche web

    private func gemini(_ json: String) -> Data {
        try! JSONSerialization.data(withJSONObject: ["candidates": [["content": ["parts": [["text": json]]]]]])
    }

    func testWebAnswerIsCheckedOnThePage() async {
        StubURLProtocol.routes = [
            ("generativelanguage", 200, gemini(#"{"name":"京のもめん","kind":"food","ingredients":"大豆、凝固剤","kcal":72,"fat":4.2,"saturatedFat":0.9,"salt":0.01,"basis":100,"source":"https://shop.example.jp/tofu"}"#)),
            ("shop.example.jp", 200, Data("<h1>京のもめん</h1><p>原材料 大豆、凝固剤</p><p>100gあたり エネルギー 72kcal</p><p>脂質 4.2g</p>".utf8)),
        ]
        guard case .found(let r, let page) = await WebProductSearch.find(barcode: "4971896667928", key: "k") else { return XCTFail() }
        XCTAssertEqual(page, "shop.example.jp")
        XCTAssertEqual(r.nutriments?.energyKcal, 72)
        XCTAssertNil(r.nutriments?.saturatedFat, "0,9 n'est pas sur la page : inventé")
        XCTAssertFalse(StubURLProtocol.requested.contains { $0.absoluteString.contains("key=") }, "la clé n'est jamais dans l'adresse")
    }

    func testPageAboutAnotherProductIsRefused() async {
        StubURLProtocol.routes = [
            ("generativelanguage", 200, gemini(#"{"name":"Tofu Kyoto Deluxe","kcal":72,"source":"https://shop.example.jp/x"}"#)),
            ("shop.example.jp", 200, Data("<p>Chaussures de sport 72</p>".utf8)),
        ]
        let r = await WebProductSearch.find(barcode: "4971896667928", key: "k")
        XCTAssertEqual(r, .nothing)
    }

    func testUnsafeSourcesAreNotOpened() {
        for s in ["http://a.com/x", "file:///etc/passwd", "https://localhost/x", "javascript:alert(1)", ""] {
            XCTAssertNil(WebProductSearch.source("{\"source\":\"\(s)\"}"), s)
        }
        XCTAssertNotNil(WebProductSearch.source(#"{"source":"https://a.com/x"}"#))
    }

    func testQuotaIsExplained() async {
        StubURLProtocol.routes = [("generativelanguage", 429, Data())]
        guard case .unavailable(let m) = await WebProductSearch.find(barcode: "1", key: "k") else { return XCTFail() }
        XCTAssertTrue(m.contains("limite"))
    }
}
