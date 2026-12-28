import XCTest
@testable import LifeOS

/// Creatine scannee au Portugal, fruit pris en photo, aliment pour perruche: tout a une fiche et une note.
final class ShopCatalogTests: XCTestCase {

    override func setUp() {
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [StubURLProtocol.self]
        ProductCatalog.session = URLSession(configuration: c)
        WorldFood.current = .empty
        CosmeticIndex.current = .empty
        StubURLProtocol.routes = []; StubURLProtocol.failWith = nil; StubURLProtocol.requested = []
        ProductCache.directory = FileManager.default.temporaryDirectory.appendingPathComponent("shops-\(UUID())")
    }
    override func tearDown() { WorldFood.current = .shared; ProductCache.clear(); CosmeticIndex.current = .shared }

    private func reply(_ json: String) throws -> ProductServer.Reply { try JSONDecoder().decode(ProductServer.Reply.self, from: Data(json.utf8)) }

    /// Vraie reponse du serveur pour la creatine d'Auchan (28 dec. 2026).
    private let creatine = #"{"code":"8410191787307","status":"found","name":"Creatina mono-hidratada Auchan Eat'n Move em pó 150g","brand":"AUCHAN EAT'N MOVE","kind":"supplement","category":"Creatina","ingredients":"Creatina mono-hidratada (100 %). Pode conter vestígios de GLÚTEN, OVOS","nutriments":{"kcal":0,"fat":0,"saturatedFat":0,"carbohydrates":null,"sugars":0,"salt":0,"proteins":0,"fiber":null},"source":"https://www.auchan.pt/x","image":"https://www.auchan.pt/a.jpg","country":"PT","from":"www.auchan.pt","actives":null,"micros":null}"#

    // MARK: Fiche du magasin

    func testAProductKnownOnlyByAShopIsFoundByItsBarcode() async {
        StubURLProtocol.routes = [("/v1/catalog/8410191787307", 200, Data(creatine.utf8))]
        let (r, trace) = await ProductCatalog.lookup(barcode: "8410191787307")
        guard case .found(let p) = r else { return XCTFail("\(r) \(trace.summary)") }
        XCTAssertEqual(p.imageURL?.host, "www.auchan.pt")
        XCTAssertEqual(p.countries, ["en:portugal"])
        XCTAssertEqual(p.origin, "auchan.pt")
        let s = ProductScore.evaluate(p)
        XCTAssertEqual(s.method, "Compléments")
        XCTAssertEqual(s.value, 90, "un seul ingrédient, dose libre, sans sucre, aucun contrôle indépendant écrit")
        XCTAssertFalse(s.provisional)
    }

    func testAShopFillsHolesButNeverReplacesKnownData() throws {
        var known = CatalogProduct(barcode: "1", source: .food, name: "Bolachas")
        known.nutriments = .init(energyKcal: 417, sugars: 2.2)
        known.imageURL = URL(string: "https://images.openfoodfacts.org/x.jpg"); known.imageFromProducer = false
        let shop = try XCTUnwrap(ShopCatalog.product(from: reply(#"{"status":"found","name":"Autre nom","kind":"food","ingredients":"Farinha de trigo, azeite","nutriments":{"kcal":500,"fat":12,"saturatedFat":1.8,"carbohydrates":64,"sugars":50,"salt":0.1,"proteins":12,"fiber":6},"image":"https://shop.pt/b.jpg","from":"shop.pt"}"#), code: "1"))
        let m = ShopCatalog.merged(known, with: shop)
        XCTAssertEqual(m.name, "Bolachas")
        XCTAssertEqual(m.nutriments.energyKcal, 417); XCTAssertEqual(m.nutriments.sugars, 2.2); XCTAssertEqual(m.nutriments.saturatedFat, 1.8)
        XCTAssertEqual(m.ingredientsText, "Farinha de trigo, azeite")
        XCTAssertEqual(m.imageURL?.host, "shop.pt", "la photo d'un client laisse la place à celle du magasin")
        XCTAssertEqual(m.filledFrom, "shop.pt")
        var official = known; official.imageFromProducer = true
        XCTAssertEqual(ShopCatalog.merged(official, with: shop).imageURL?.host, "images.openfoodfacts.org")
        XCTAssertEqual(ShopCatalog.merged(known, with: nil), known)
    }

    /// Un shampoing range par erreur dans l'alimentation ne donne pas ses ingredients a un aliment.
    func testAShopProductOfAnotherKindGivesNoIngredients() throws {
        let known = CatalogProduct(barcode: "1", source: .food, name: "Aveia")
        let shop = try XCTUnwrap(ShopCatalog.product(from: reply(#"{"status":"found","name":"Champô de aveia","kind":"cosmetic","ingredients":"Aqua, Parfum"}"#), code: "1"))
        XCTAssertNil(ShopCatalog.merged(known, with: shop).ingredientsText)
    }

    func testForeignRegistryMedicineKeepsItsSourceAndIsScoredOnExcipients() throws {
        let p = try XCTUnwrap(ShopCatalog.product(from: reply(#"{"status":"found","name":"Ben-u-ron 500 mg","brand":"Bene","kind":"medicine","category":"Comprimidos · Oral","ingredients":"lactose, amidon de maïs, stéarate de magnésium","actives":["Paracetamol 500 mg"],"source":"https://registre.example/1","country":"PT","from":"Registre"}"#), code: "5601"))
        XCTAssertTrue(p.isMedicine)
        XCTAssertEqual(p.medicine?.database, "Registre"); XCTAssertEqual(p.medicine?.pageURL?.host, "registre.example")
        XCTAssertEqual(p.medicine?.isOral, true)
        let s = ProductScore.evaluate(p)
        XCTAssertNotNil(s.value); XCTAssertTrue(s.flags.contains { $0.name == "Lactose" })
    }

    /// Deux medicaments du meme registre ne partagent jamais leur note estimee, et la substance
    /// ecrite en latin ou en anglais retrouve les boites francaises.
    func testRegistryMedicinesAreEstimatedOneByOne() throws {
        func med(_ code: String, _ active: String) throws -> CatalogProduct {
            try XCTUnwrap(ShopCatalog.product(from: reply(#"{"status":"partial","name":"Zzq \#(code)","kind":"medicine","actives":["\#(active)"],"source":"https://moh.example/","from":"Registre"}"#), code: code))
        }
        let a = try med("2802024201023", "PRAVASTATIN"), b = try med("5944736001199", "Amoxicillinum")
        XCTAssertNotEqual(ProductEstimate.key(a), ProductEstimate.key(b))
        for (p, french) in [(a, "pravastatine"), (b, "amoxicilline")] {
            let hit = try XCTUnwrap(MedicineCatalog.index.search(XCTUnwrap(MedicineCatalog.substanceStem(p)), limit: 1, homeopathy: false).first)
            XCTAssertTrue(PetLabel.fold(hit.name + " " + hit.substances.joined(separator: " ")).contains(french), hit.name)
        }
    }

    // MARK: Complements 2.0

    private func supplement(_ name: String, _ ingredients: String?, brand: String? = nil) -> CatalogProduct {
        var p = CatalogProduct(barcode: "1", source: .food, name: name)
        p.categories = ["en:dietary-supplements"]; p.brand = brand
        if let ingredients { p.setPhotographedIngredients(ingredients) }
        return p
    }

    func testPureCreatineIsRecognisedInSeveralLanguages() {
        for (n, b) in [("SUPLEMENTO PROZIS CREATINA 150G", "PROZIS"), ("Créatine monohydrate en poudre 300 g", nil), ("100% Creatine Monohydrate Powder", nil), ("Kreatin Monohydrat Pulver 500g", nil)] as [(String, String?)] {
            XCTAssertEqual(ProductScore.pureSubstance(supplement(n, nil, brand: b)), "Créatine", n)
            let s = ProductScore.evaluate(supplement(n, nil, brand: b))
            XCTAssertEqual(s.value, 90, n); XCTAssertTrue(s.provisional, "sans liste lue, la note reste provisoire")
        }
        for n in ["Creatina + BCAA cereja 200g", "Creatine gummies", "Creatina monohidratada 180 caps", "Creatine orange 250 g", "Pre-workout créatine caféine"] {
            XCTAssertNil(ProductScore.pureSubstance(supplement(n, nil)), n)
        }
        XCTAssertNil(ProductScore.pureSubstance(supplement("Creatina 200g", "Creatina, aroma, sucralose")), "la liste contredit le nom")
    }

    func testPurityLabelIsTheOnlyManufacturingPoint() {
        let plain = ProductScore.evaluate(supplement("Créatine 300 g", "Créatine monohydrate"))
        let tested = ProductScore.evaluate(supplement("Créatine Creapure 300 g", "Créatine monohydrate"))
        XCTAssertEqual(plain.value, 90); XCTAssertEqual(tested.value, 100)
    }

    func testFlavouredCreatineLosesPointsForItsSweetener() {
        var p = supplement("Creatina Goldnutrition monohydrate banana 200 g", "monoidrato de creatina [95%], aroma, acidificantes (ácido cítrico), edulcorante (sucralose)")
        p.nutriments.sugars = 0
        XCTAssertEqual(ProductScore.evaluate(p).value, 80)
    }

    func testDoseIsReadAfterTheNameAndHighCaffeineIsCapped() {
        XCTAssertEqual(ProductScore.dose(of: ["caffeine"], in: "caffeine anhydrous 300 mg\ntaurine 1 g"), 0.3)
        XCTAssertNil(ProductScore.dose(of: ["caffeine"], in: "caffeine\ntaurine 1 g"), "la dose de la ligne suivante est celle d'un autre actif")
        var p = supplement("Pre-workout", "Caffeine, Citric acid"); p.actives = ["Caffeine Anhydrous 500 mg"]
        let s = ProductScore.evaluate(p)
        XCTAssertTrue(s.flags.contains { $0.name == "Dose élevée de caféine" }); XCTAssertLessThanOrEqual(s.value!, 49)
    }

    // MARK: Fruits

    func testFruitNamesFromThePhoneAndFromTheServer() {
        XCTAssertEqual(RawProduce.find("banana")?.name, "Banane")
        XCTAssertEqual(RawProduce.find("bell_pepper")?.name, "Poivron")
        XCTAssertEqual(RawProduce.find("Strawberries")?.name ?? RawProduce.find("strawberry")?.name, "Fraise")
        XCTAssertEqual(RawProduce.find("Pomme Golden")?.name, "Pomme")
        XCTAssertEqual(RawProduce.find("Maçã")?.name, "Pomme")
        for no in ["apple juice", "strawberry yogurt", "computer", "", "pizza"] { XCTAssertNil(RawProduce.find(no), no) }
        XCTAssertEqual(Set(RawProduce.items.map(\.name)).count, RawProduce.items.count)
        for i in RawProduce.items { XCTAssertNotNil(RawProduce.product(i), "\(i.name) : absent de la table Ciqual") }
    }

    /// Demande de Theo: un fruit tres sucre est moins bien note, avec le meme bareme que le reste.
    func testSweeterFruitScoresLower() throws {
        func note(_ n: String) throws -> Int { try XCTUnwrap(ProductScore.evaluate(XCTUnwrap(RawProduce.product(XCTUnwrap(RawProduce.find(n))))).value) }
        let strawberry = try note("fraise"), grape = try note("raisin"), carrot = try note("carotte")
        XCTAssertGreaterThan(strawberry, grape)
        XCTAssertGreaterThanOrEqual(grape, 60, "un fruit reste un bon aliment")
        XCTAssertGreaterThanOrEqual(carrot, 75)
        let r = ProductScore.evaluate(try XCTUnwrap(RawProduce.product(XCTUnwrap(RawProduce.find("banane")))))
        XCTAssertEqual(r.method, "Aliments"); XCTAssertFalse(r.provisional)
    }

    func testAPhotoWithTextIsNeverAFruit() {
        var look = PhotoFinder.Look(); look.labels = [("fruit", 0.95), ("banana", 0.9)]
        XCTAssertEqual(PhotoFinder.produce(look)?.name, "Banane")
        look.pieces = [("Banana chips salted", .init(x: 0, y: 0, width: 0.5, height: 0.1))]
        XCTAssertNil(PhotoFinder.produce(look))
        look.pieces = []; look.labels = [("apple", 0.8), ("peach", 0.75)]
        XCTAssertNil(PhotoFinder.produce(look), "deux fruits aussi sûrs : on ne choisit pas")
    }

    // MARK: Photo d'un paquet

    func testHeadlineKeepsTheBigWords() {
        let pieces: [(text: String, box: CGRect)] = [
            ("PROZIS", .init(x: 0, y: 0.8, width: 0.6, height: 0.12)), ("CREATINE CREAPURE", .init(x: 0, y: 0.5, width: 0.7, height: 0.08)),
            ("USED BY TOP ATHLETES", .init(x: 0, y: 0.2, width: 0.4, height: 0.05)), ("Zona Franca Industrial, Plataforma 28", .init(x: 0, y: 0.05, width: 0.9, height: 0.012)), ("150 g", .init(x: 0, y: 0.3, width: 0.2, height: 0.05)),
        ]
        XCTAssertEqual(PhotoFinder.headline(pieces), "PROZIS CREATINE CREAPURE")
    }

    func testOnlyAClearWinnerOpensByItself() {
        func h(_ m: Double, _ c: String) -> ShopCatalog.Hit { .init(code: c, name: c, brand: nil, kind: nil, match: m) }
        XCTAssertTrue(PhotoFinder.isSure([h(0.95, "a"), h(0.6, "b")]))
        XCTAssertFalse(PhotoFinder.isSure([h(0.95, "a"), h(0.9, "b")]), "deux produits proches : l'utilisateur choisit")
        XCTAssertFalse(PhotoFinder.isSure([h(0.6, "a")])); XCTAssertFalse(PhotoFinder.isSure([]))
        XCTAssertEqual(PhotoFinder.merge([[h(0.5, "a"), h(0.7, "b")], [h(0.9, "a")]]).map(\.code), ["a", "b"])
    }

    /// Vraies propositions pour la photo du pot Prozis (28 dec. 2026).
    func testTheBrandOnTheJarComesFirst() {
        func h(_ c: String, _ n: String, _ b: String, _ k: String, _ m: Double) -> ShopCatalog.Hit { .init(code: c, name: n, brand: b, kind: k, match: m) }
        let r = PhotoFinder.ranked([h("1", "Creapure Creatine 5g", "MTS Nutrition", "supplement", 0.96), h("2", "Suplemento Prozis Creatina 150g", "Prozis", "supplement", 0.76),
                                    h("3", "Barra Proteina Creatina Prozis 80g", "Prozis", "food", 0.74)], brand: "PROZIS", kind: "supplement")
        XCTAssertEqual(r.map(\.code), ["2", "3", "1"])
        XCTAssertTrue(PhotoFinder.isSure(r, branded: true))
    }

    // MARK: Alcool d'autres pays

    func testPortugueseWineIsAlcoholButVinegarIsNot() {
        func drink(_ n: String, _ tags: [String] = ["en:beverages"]) -> Double? { var p = CatalogProduct(barcode: "1", source: .food, name: n); p.categories = tags; return p.alcoholDegree }
        XCTAssertEqual(drink("Vinho Branco Quinta do Carmo 750ml"), 12)
        XCTAssertEqual(drink("Cockburn's White Heights Vinho do Porto"), 19)
        XCTAssertEqual(drink("Licor Beirão 70cl"), 40)
        XCTAssertNil(drink("Vinagre de vinho tinto")); XCTAssertNil(drink("Coq au vin", [])); XCTAssertNil(drink("Vinho sem álcool"))
    }

    // MARK: Autres animaux

    private func pet(_ name: String, _ ingredients: String?, fibre: Double? = nil, protein: Double? = nil) -> CatalogProduct {
        var p = CatalogProduct(barcode: "1", source: .pet, name: name); p.ingredientsText = ingredients
        if fibre != nil || protein != nil { p.petAnalysis = .init(protein: protein, fibre: fibre) }
        return p
    }

    func testRabbitBirdAndFishFoodHaveAScore() {
        let hay = ProductScore.evaluate(pet("Granulés pour lapins", "Fléole des prés 60 %, luzerne, trèfle", fibre: 25))
        let sweet = ProductScore.evaluate(pet("Mélange pour lapins", "Blé, maïs, miel, colorants", fibre: 8))
        XCTAssertEqual(hay.method, ProductScore.otherAnimalMethod)
        XCTAssertEqual(hay.value, 100); XCTAssertLessThan(sweet.value!, 30)
        XCTAssertGreaterThanOrEqual(ProductScore.evaluate(pet("Mistura para periquitos", "Milheto, alpista, aveia", protein: 13)).value!, 90)
        XCTAssertGreaterThanOrEqual(ProductScore.evaluate(pet("Flocos para peixes", "Peixe e subprodutos de peixe, cereais, algas", protein: 46)).value!, 75)
        XCTAssertNil(ProductScore.evaluate(pet("Granulés pour lapins", nil)).value)
        XCTAssertTrue(ProductScore.evaluate(pet("Graines sans colorants pour perruches", "Millet, sans colorants")).flags.isEmpty)
    }

    func testPortugueseCatAndDogFoodIsRecognised() {
        XCTAssertEqual(ProductScore.species(pet("Ração para gatinhos com frango", nil)), .cat)
        XCTAssertEqual(ProductScore.species(pet("Ração para cães adultos", nil)), .dog)
        XCTAssertEqual(ProductScore.species(pet("Сухой корм для кошек", nil)), .cat)
    }
}
