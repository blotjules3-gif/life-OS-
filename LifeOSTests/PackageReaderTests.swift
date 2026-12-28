import XCTest
@testable import LifeOS

/// Scans qui ne trouvaient rien, et lecture de l'emballage (demande du 27 dec. 2026).
final class PackageReaderTests: XCTestCase {

    override func setUp() {
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [StubURLProtocol.self]
        ProductCatalog.session = URLSession(configuration: c)
        WorldFood.current = .empty
        StubURLProtocol.routes = []; StubURLProtocol.failWith = nil; StubURLProtocol.requested = []
        let reset = expectation(description: "budget")
        Task { await CatalogBudget.shared.reset(); reset.fulfill() }
        wait(for: [reset], timeout: 2)
        ProductCache.directory = FileManager.default.temporaryDirectory.appendingPathComponent("pack-\(UUID())")
    }
    override func tearDown() { WorldFood.current = .shared; ProductCache.clear() }

    private let hit = Data(#"{"page_count":1,"hits":[{"code":"3017620422003","product_name":"Nutella","product_type":"food","ingredients_text":"sucre","additives":["en:e322"],"nutriments":{"energy-kcal_100g":539,"sugars_100g":56,"saturated-fat_100g":10.6,"salt_100g":0.1}}]}"#.utf8)

    // MARK: Scan

    /// La cause des scans vides: la base refuse apres 10 fiches par minute.
    func testRefusedScanIsFoundThroughTheSearchEngine() async {
        StubURLProtocol.routes = [("api/v3/product", 429, Data()), ("search.openfoodfacts.org", 200, hit)]
        let (r, trace) = await ProductCatalog.lookup(barcode: "3017620422003")
        guard case .found(let p) = r else { return XCTFail("\(r)") }
        XCTAssertNotNil(ProductScore.evaluate(p).value)
        XCTAssertFalse(ProductScore.evaluate(p).provisional)
        XCTAssertFalse(trace.usedLegacy)
        XCTAssertEqual(StubURLProtocol.openRequests.count, 2)
    }

    func testCrowdedMinuteGoesStraightToTheSearchEngine() async {
        for _ in 0..<CatalogBudget.baseLimit { await CatalogBudget.shared.noteScan() }
        StubURLProtocol.routes = [("search.openfoodfacts.org", 200, hit)]
        guard case .found = await ProductCatalog.product(barcode: "3017620422003") else { return XCTFail() }
        XCTAssertEqual(StubURLProtocol.openRequests.map(\.host), ["search.openfoodfacts.org"])
    }

    func testBackgroundReadingsLeaveRoomForScans() async {
        let b = CatalogBudget()
        var taken = 0
        for _ in 0..<20 where await b.take() { taken += 1 }
        XCTAssertLessThanOrEqual(taken, CatalogBudget.baseLimit / 2)
        let crowded = await b.scanIsCrowded()
        XCTAssertFalse(crowded, "un scan doit encore passer")
    }

    /// Ouvrir Yuko relisait jusqu'a 15 fiches une par une.
    @MainActor func testStaleRecordsAreReadInOneRequest() async throws {
        let store = ProductStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("store-\(UUID())"))
        for i in 1...12 {
            var p = CatalogProduct(barcode: i == 1 ? "3017620422003" : "30000000000\(i + 10)", source: .food, name: "P\(i)")
            p.fetchedAt = .distantPast
            try store.record(p)
        }
        StubURLProtocol.routes = [("search.openfoodfacts.org", 200, hit), ("api/v3/product", 404, Data(#"{"status":"failure"}"#.utf8))]
        await store.refreshUnscored()
        XCTAssertEqual(StubURLProtocol.requested.filter { $0.host == "search.openfoodfacts.org" && $0.absoluteString.contains("3017620422003") }.count, 1)
        XCTAssertLessThanOrEqual(StubURLProtocol.requested.filter { $0.absoluteString.contains("api/v3/product") }.count, 5)
        XCTAssertEqual(store.history.first { $0.barcode == "3017620422003" }?.name, "Nutella")
    }

    /// Un QR code vers un site n'est pas un code produit.
    func testOnlyProductCodesLeaveTheScanner() {
        XCTAssertEqual(Barcode.productCode("3017620422003"), "3017620422003")
        XCTAssertEqual(Barcode.productCode("https://id.gs1.org/01/03017620422003/10/AB"), "3017620422003")
        XCTAssertNil(Barcode.productCode("https://www.marque.fr/p/30176204"))
        XCTAssertNil(Barcode.productCode("3017620422004"), "chiffre de contrôle faux : mauvaise lecture")
        XCTAssertNil(Barcode.productCode("LOT 12345678"))
    }

    func testUPCE() {
        XCTAssertEqual(Barcode.upcA(fromE: "04252614"), "042100005264")
        XCTAssertEqual(Barcode.productCode("04252614"), "04252614")
        XCTAssertTrue(Barcode.normalize("04252614")!.candidates.contains("0042100005264"))
        XCTAssertFalse(Barcode.normalize("20289102")!.candidates.contains { $0.count == 12 }, "un EAN-8 valide reste lui-même")
    }

    // MARK: Tableau, sans IA

    func testTablesInSeveralLanguages() {
        let de = NutritionLabelParser.parse("Nährwerte je 100 g\nBrennwert 483 kJ / 115 kcal\nFett 10 g\ndavon gesättigte Fettsäuren 6,5 g\nKohlenhydrate 3,8 g\ndavon Zucker 3,3 g\nEiweiß 2,8 g\nSalz 0,10 g")
        XCTAssertEqual([de.kcal, de.fat, de.saturatedFat, de.carbohydrates, de.sugars, de.proteins, de.salt], [115, 10, 6.5, 3.8, 3.3, 2.8, 0.1])
        let pt = NutritionLabelParser.parse("Energia 1650 kJ 394 kcal\nLípidos 12 g\ndos quais saturados 4 g\ndos quais açúcares 8 g\nProteínas 7 g\nSal 0,5 g")
        XCTAssertEqual([pt.kcal, pt.saturatedFat, pt.sugars, pt.proteins, pt.salt], [394, 4, 8, 7, 0.5])
    }

    func testPortionColumnFirst() {
        let v = NutritionLabelParser.parse("Par portion (30 g) Pour 100 g\nÉnergie 118 kcal 394 kcal\nSucres 2,4 g 8 g\nSel 0,15 g 0,5 g")
        XCTAssertEqual([v.kcal, v.sugars, v.salt], [394, 8, 0.5])
    }

    func testReferenceIntakePercentIsNotAValue() {
        XCTAssertEqual(NutritionLabelParser.parse("Sucres 12% 8 g").sugars, 8)
    }

    /// Virgule perdue: "3,3" lu "33".
    func testImpossibleValueIsDroppedAlone() {
        let n = LabelText.nutriments("Énergie 552 kcal\nMatières grasses 31 g\ndont acides gras saturés 33 g\nSucres 55 g\nSel 0,13 g")
        XCTAssertNil(n?.saturatedFat)
        XCTAssertEqual(n?.sugars, 55)
    }

    // MARK: IA

    private func photo(_ lines: [String]) -> PackagePhoto {
        let ctx = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        return PackagePhoto(image: ctx.makeImage()!, pieces: lines.enumerated().map {
            ($0.element, CGRect(x: 0, y: 0.95 - Double($0.offset) * 0.05, width: 0.5, height: $0.offset == 0 ? 0.04 : 0.02))
        })
    }

    private func read(_ photos: [PackagePhoto], _ json: String) async -> PackageReading {
        await PackageReader.read(photos, useAppleIntelligence: false) { _, _ in (json, "Test") }
    }

    func testAIFillsWhatTheRulesMissed() async {
        let photos = [photo(["CROQ'NOIX", "Maison Test"]), photo(["Ingrédients : noix, sucre, sel."]), photo(["Énergie 600 kcal", "Sucres 20 g", "AGS 5 g", "Sel 0,3 g"])]
        let r = await read(photos, #"```json {"name":"Croq'noix","brand":"Maison Test","kind":"food","ingredients":"noix, sucre, sel","kcal":600,"sugars":20,"saturatedFat":5,"salt":0.3}```"#)
        XCTAssertEqual(r.brand, "Maison Test")
        XCTAssertEqual(r.nutriments?.saturatedFat, 5)
        XCTAssertEqual(r.engine, "Test")
        var d = PackageDraft(); d.apply(r)
        let s = ProductScore.evaluate(d.product(barcode: "123"))
        XCTAssertNotNil(s.value)
        XCTAssertFalse(s.provisional)
    }

    /// Une valeur inventee ne fait jamais une note.
    func testInventedValuesAreThrownAway() async {
        let r = await read([photo(["Énergie 600 kcal", "Sucres 20 g"])],
                           #"{"name":"Nutella","kind":"food","ingredients":"huile de palme, cacao maigre, noisettes","kcal":600,"sugars":20,"saturatedFat":10.6,"salt":0.107}"#)
        XCTAssertNil(r.name); XCTAssertNil(r.ingredients)
        XCTAssertNil(r.nutriments?.saturatedFat); XCTAssertNil(r.nutriments?.salt)
        XCTAssertEqual(r.nutriments?.energyKcal, 600)
    }

    func testEnergyMayComeFromKilojoules() {
        XCTAssertEqual(PackageReader.grounded(.init(energyKcal: 394), in: "Énergie 1650 kJ")?.energyKcal, 394)
        XCTAssertNil(PackageReader.grounded(.init(energyKcal: 500), in: "Énergie 1650 kJ"))
        // Vu sur une canette: 195 kJ pris pour 195 kcal.
        XCTAssertEqual(PackageReader.grounded(.init(energyKcal: 195), in: "195 kJ / 46 kcal")?.energyKcal, 46)
        XCTAssertEqual(PackageReader.grounded(.init(energyKcal: 394), in: "1650 kJ / 394 kcal, 94 g")?.energyKcal, 394)
    }

    func testUselessAnswerFallsBackToTheRules() async {
        let r = await read([photo(["Ingrédients : noix, sucre, sel."])], "Je ne peux pas lire cette photo.")
        XCTAssertEqual(r.ingredients, "noix, sucre, sel")
        XCTAssertNil(r.engine)
    }

    // MARK: Fiche

    func testANewReadingNeverErasesACorrection() {
        var d = PackageDraft()
        d.apply(.init(name: "Croqnoi", nutriments: .init(energyKcal: 60)))
        d.name = "Croq'noix"
        d.apply(.init(name: "Croqnoi", brand: "Test", ingredients: "noix", nutriments: .init(energyKcal: 600, sugars: 20)))
        XCTAssertEqual(d.name, "Croq'noix")
        XCTAssertEqual(d.brand, "Test")
        XCTAssertEqual(d.nutrition.nutriments.energyKcal, 600, "la lecture d'avant est remplacée")
        d.nutrition.values[.sugars] = "22"
        d.apply(.init(nutriments: .init(energyKcal: 600, sugars: 20)))
        XCTAssertEqual(d.nutrition.nutriments.sugars, 22)
    }

    func testTypeChoosesTheMethod() {
        func method(_ k: PackageReading.Kind, _ list: String) -> String {
            var d = PackageDraft(); d.kind = k; d.ingredients = list
            return ProductScore.evaluate(d.product(barcode: "123")).method
        }
        XCTAssertEqual(method(.drink, "eau, sucre"), "Boissons")
        XCTAssertEqual(method(.supplement, "zinc"), "Compléments")
        XCTAssertEqual(method(.medicine, "lactose"), ProductScore.medicineMethod)
        XCTAssertEqual(method(.household, "aqua, sodium laureth sulfate, parfum"), "Produits ménagers")
        XCTAssertTrue(method(.cosmetic, "aqua, glycerin, parfum").hasPrefix("Cosm"))
        XCTAssertTrue(method(.pet, "poulet, riz").hasPrefix("Animaux"))
    }
}
