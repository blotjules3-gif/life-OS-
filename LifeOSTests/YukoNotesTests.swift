import XCTest
@testable import LifeOS

/// Analyse du 27 decembre: 39 produits notes sur 80 dans les premiers resultats.
/// Un test par cause.
final class YukoNotesTests: XCTestCase {

    override func setUp() {
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [StubURLProtocol.self]
        ProductCatalog.session = URLSession(configuration: c)
        WorldFood.current = .empty
        CosmeticIndex.current = .empty   // ces tests parlent de la base en ligne
        StubURLProtocol.routes = []; StubURLProtocol.failWith = nil; StubURLProtocol.requested = []
        let reset = expectation(description: "budget")
        Task { await CatalogBudget.shared.reset(); reset.fulfill() }
        wait(for: [reset], timeout: 2)
        ProductCache.directory = FileManager.default.temporaryDirectory.appendingPathComponent("yuko-\(UUID())")
    }
    override func tearDown() { WorldFood.current = .shared; ProductCache.clear(); CosmeticIndex.current = .shared }

    private func json(_ s: String) -> Data { Data(s.utf8) }

    private func food(_ code: String = "1", _ name: String = "P", ingredients: String? = "lait", additives: [String] = [],
                      sugars: Double? = 1) -> CatalogProduct {
        var p = CatalogProduct(barcode: code, source: .food, name: name)
        p.ingredientsText = ingredients; p.additives = additives
        p.nutriments = .init(energyKcal: 100, sugars: sugars, saturatedFat: 0.5, salt: 0.1)
        return p
    }

    // MARK: Recherche

    /// Assez de produits francais: une seule requete, des fiches completes, une note.
    func testFrenchSearchReturnsFullRecordsInOneRequest() async {
        let products = (1...24).map { #"{"code":"\#($0)","product_name":"Yaourt \#($0)","product_type":"food","countries_tags":["en:france"],"ingredients_text":"lait","additives_tags":[],"nutriments":{"energy-kcal_100g":60,"sugars_100g":4,"saturated-fat_100g":1,"salt_100g":0.1}}"# }
        StubURLProtocol.routes = [("search.pl", 200, json(#"{"count":300,"products":[\#(products.joined(separator: ","))]}"#))]
        guard case .results(let items, let more) = await ProductCatalog.search("yaourt") else { return XCTFail() }
        XCTAssertEqual(items.count, 24)
        XCTAssertTrue(more)
        XCTAssertTrue(items.allSatisfy { ProductScore.evaluate($0).value != nil })
        XCTAssertEqual(StubURLProtocol.requested.count, 1)
    }

    /// Peu de produits francais: le reste du monde complete, sans doublon.
    func testThinFrenchResultIsCompletedWithTheWorld() async {
        StubURLProtocol.routes = [
            ("search.pl", 200, json(#"{"count":1,"products":[{"code":"1","product_name":"Marmite A","ingredients_text":"levure","countries_tags":["en:france"]}]}"#)),
            ("search.openfoodfacts.org", 200, json(#"{"page_count":3,"hits":[{"code":"1","product_name":"Marmite A"},{"code":"2","product_name":"Marmite B","countries":["en:united-kingdom"]}]}"#)),
        ]
        guard case .results(let items, let more) = await ProductCatalog.search("marmite") else { return XCTFail() }
        XCTAssertEqual(Set(items.map(\.barcode)), ["1", "2"])
        XCTAssertEqual(items.count, 2)
        XCTAssertTrue(more)
    }

    /// Le moteur de recherche a renomme ses listes et prefixe ses marques.
    func testRenamedIndexFieldsAreRead() async {
        StubURLProtocol.routes = [
            ("search.pl", 503, Data()),
            ("search.openfoodfacts.org", 200, json(#"{"page_count":1,"hits":[{"code":"1","product_name":"Jambon","brands":["xx:Herta"],"countries":["en:france"],"categories":["en:hams"],"additives":["en:e250"],"labels":["en:organic"],"allergens":["en:milk"],"traces":["en:nuts"]}]}"#)),
        ]
        guard case .results(let items, _) = await ProductCatalog.search("jambon"), let p = items.first else { return XCTFail() }
        XCTAssertEqual(p.brand, "Herta")
        XCTAssertEqual(p.categories, ["en:hams"]); XCTAssertEqual(p.additives, ["en:e250"])
        XCTAssertEqual(p.countries, ["en:france"]); XCTAssertEqual(p.labels, ["en:organic"])
        XCTAssertEqual(p.allergens, ["en:milk"]); XCTAssertEqual(p.traces, ["en:nuts"])
    }

    /// Dix fiches vides nommees "Yaourt" ne passent plus devant un vrai produit.
    func testEmptyRecordsNeverHideRealProducts() {
        let shell = CatalogProduct(barcode: "1", source: .food, name: "Yaourt")
        let r = ProductCatalog.rankByQuery(.results([shell, food("2", "Skyr nature"), food("3", "Yaourt nature")], hasMore: false), "yaourt")
        guard case .results(let items, _) = r else { return XCTFail() }
        XCTAssertEqual(items.map(\.barcode), ["3", "2", "1"])
    }

    /// Vu au simulateur: les deodorants "Magnesium" passaient devant les magnesiums.
    func testSupplementWithUnknownDoseStaysInFront() {
        var pill = CatalogProduct(barcode: "1", source: .food, name: "Magnésium"); pill.categories = ["en:dietary-supplements"]; pill.ingredientsText = "magnésium"
        var deo = CatalogProduct(barcode: "2", source: .beauty, name: "Déodorant magnesium"); deo.ingredientsText = "Aqua, Glycerin, Parfum"
        guard case .results(let items, _) = ProductCatalog.rankByQuery(.results([pill, deo], hasMore: false), "magnesium") else { return XCTFail() }
        XCTAssertEqual(items.map(\.barcode), ["1", "2"])
    }

    func testPluralQueryFindsSingularName() {
        let r = ProductCatalog.rankByQuery(.results([food("1", "Biscuit"), food("2", "Pâte à tartiner")], hasMore: false), "pates")
        guard case .results(let items, _) = r else { return XCTFail() }
        XCTAssertEqual(items.first?.barcode, "2")
    }

    // MARK: Shampoings dans la base alimentaire

    func testShampooFromTheFoodBaseUsesTheCosmeticMethodAndAppearsOnce() async {
        let shampoo = #"{"code":"3600551119816","product_type":"beauty","product_name":"Shampoing doux","categories_tags":["en:shampoos","en:open-beauty-facts"],"ingredients_text":"Aqua, Glycerin, Coco-Betaine"}"#
        StubURLProtocol.routes = [("search.pl", 200, json(#"{"count":1,"products":[\#(shampoo)]}"#))]
        guard case .results(let items, _) = await ProductCatalog.search("shampoing", kind: .all) else { return XCTFail() }
        XCTAssertEqual(items.map(\.barcode), ["3600551119816"], "une seule ligne, pas une par base")
        XCTAssertEqual(items.first?.source, .beauty)
        XCTAssertEqual(items.first.map { ProductScore.evaluate($0).method }, "Cosmétiques")
        guard case .results(let foods, _) = await ProductCatalog.search("shampoing", kind: .food) else { return XCTFail() }
        XCTAssertTrue(foods.isEmpty, "pas de shampoing dans « Aliments »")
    }

    // MARK: Note provisoire

    func testOnlyIngredientsMissingGivesAProvisionalScore() {
        let full = ProductScore.evaluate(food()), prov = ProductScore.evaluate(food(ingredients: nil))
        XCTAssertFalse(full.provisional)
        XCTAssertTrue(prov.provisional)
        XCTAssertEqual(full.value! - prov.value!, 15, "additifs inconnus : 15 sur 30, pas 30")
        XCTAssertEqual(prov.confidence?.level, .low)
        XCTAssertEqual(prov.missing, ["liste des ingrédients"])
    }

    func testProvisionalNeverHidesAKnownRiskyAdditiveNorAMissingNutrient() {
        let nitrite = ProductScore.evaluate(food(ingredients: nil, additives: ["en:e250", "en:e252"]))
        XCTAssertTrue(nitrite.provisional)
        XCTAssertLessThanOrEqual(nitrite.value!, 49, "plafond gardé")
        XCTAssertEqual(nitrite.components.first { $0.name == "Additifs" }?.points, 0)
        XCTAssertNil(ProductScore.evaluate(food(ingredients: nil, sugars: nil)).value)
        XCTAssertNil(ProductScore.evaluate(CatalogProduct(barcode: "1", source: .beauty, name: "Savon")).value, "un cosmétique sans liste n'a rien à noter")
    }

    // MARK: Fausses notes

    /// Feuilletes au jambon 4088600176529: 79 en fiche abregee, 14 en fiche complete.
    func testSummaryIsNeverScored() {
        var p = food(); p.isSummary = true
        XCTAssertNil(ProductScore.evaluate(p).value)
        p.isSummary = nil
        XCTAssertNotNil(ProductScore.evaluate(p).value)
    }

    func testAdditivesAreReadInAPhotographedList() {
        XCTAssertEqual(ProductScore.additives(inText: "Porc, sel, conservateur : nitrite de sodium, E 301, colorant E150d"), ["en:e150d", "en:e250", "en:e301"])
        XCTAssertEqual(ProductScore.additives(inText: "Lait, vitamine E 100 mg, sucre"), [], "une dose n'est pas un code")
        var p = food(ingredients: nil)
        p.setPhotographedIngredients("Porc, conservateur : E250")
        XCTAssertLessThanOrEqual(ProductScore.evaluate(p).value!, 49)
    }

    // MARK: Animaux

    func testSharedPetCategoryDoesNotMakeADogFoodAmbiguous() {
        func identity(_ name: String, _ cats: [String]) -> PetLabel.Identity {
            PetLabel.identity(name: name, categories: cats, declaration: nil, frontText: nil, composition: nil, brand: nil, moisture: nil)
        }
        // Fiche reelle 3760260840798.
        let dog = identity("Pâtée pour chien - Agneau au Jambon italien", ["en:dog-and-cat-food", "en:dog-food", "en:wet-dog-food"])
        XCTAssertEqual(dog.species, .dog); XCTAssertFalse(dog.ambiguous)
        XCTAssertEqual(identity("Biscuits", ["en:dog-and-cat-food", "en:cat-food"]).species, .cat)
        XCTAssertNil(identity("Pâtée", ["en:dog-and-cat-food"]).species, "la catégorie commune ne prouve rien")
        XCTAssertTrue(identity("Friandises chien et chat", []).ambiguous)
    }

    // MARK: Saisie du tableau nutritionnel

    /// Vu au simulateur le 27 dec.: tableau en deux colonnes, sel lu "100".
    func testTwoColumnLabelIsReadRowByRow() {
        func at(_ t: String, _ x: Double, _ y: Double) -> (text: String, box: CGRect) { (t, CGRect(x: x, y: y, width: 0.3, height: 0.04)) }
        let labels = ["Valeurs nutritionnelles", "Énergie", "dont acides gras saturés", "dont sucres", "Sel"]
        let values = ["Pour 100 ml", "0,9 kJ / 0,2 kcal", "0 g", "0 g", "0,02 g"]
        // Vision rend toute la colonne de gauche, puis toute celle de droite.
        let pieces = labels.enumerated().map { at($1, 0.05, 0.9 - 0.1 * Double($0)) } + values.enumerated().map { at($1, 0.6, 0.905 - 0.1 * Double($0)) }
        let v = NutritionLabelParser.parse(LabelOCR.rows(pieces))
        XCTAssertEqual(v.kcal, 0.2); XCTAssertEqual(v.saturatedFat, 0); XCTAssertEqual(v.sugars, 0); XCTAssertEqual(v.salt, 0.02)
        let wrong = NutritionLabelParser.parse((labels + values).joined(separator: "\n"))
        XCTAssertNil(wrong.salt, "l'en-tête « pour 100 ml » n'est jamais une valeur")
    }

    func testValueOfTheNextNutrientIsNeverBorrowed() {
        let v = NutritionLabelParser.parse("Sucres\nProtéines 9 g")
        XCTAssertNil(v.sugars); XCTAssertEqual(v.proteins, 9)
    }

    func testNutritionDraftKeepsTypedValuesAndRefusesTheImpossible() {
        var d = NutritionDraft()
        d.values[.salt] = "2"
        d.apply("Énergie 1650 kJ / 394 kcal\nSucres 12 g\nSel 0,5 g")
        XCTAssertEqual(d.nutriments.energyKcal, 394); XCTAssertEqual(d.nutriments.sugars, 12)
        XCTAssertEqual(d.nutriments.salt, 2, "une valeur tapée n'est pas remplacée")
        XCTAssertEqual(d.fromPhoto, [.kcal, .sugars])
        d.values[.sugars] = "120"
        XCTAssertNotNil(d.problem); XCTAssertNil(d.nutriments.sugars)
    }
}

/// Demande du 27 dec.: "tout est noté". Photo de la base, puis produits semblables.
final class YukoCompletionTests: XCTestCase {

    private func rated(_ code: String, sugars: Double) -> CatalogProduct {
        var p = CatalogProduct(barcode: code, source: .food, name: "Yaourt \(code)")
        p.categories = ["en:yogurts"]; p.ingredientsText = "lait"
        p.nutriments = .init(energyKcal: 60, sugars: sugars, saturatedFat: 1, salt: 0.1)
        return p
    }

    func testIngredientsAreCutOutOfALabel() {
        XCTAssertEqual(LabelText.ingredients("BISCUITS\nIngrédients : farine de blé, sucre, leci-\nthine de soja.\nValeurs nutritionnelles pour 100 g\nSel 1 g"),
                       "farine de blé, sucre, lecithine de soja")
        XCTAssertEqual(LabelText.ingredients("Ingrédients: lait"), "lait")
        XCTAssertNil(LabelText.ingredients("Recyclez-moi ! www.marque.fr"), "un texte sans liste ne donne pas « 0 additif »")
        XCTAssertNil(LabelText.ingredients(""))
    }

    func testImpossibleTableIsRefused() {
        XCTAssertNotNil(LabelText.nutriments("Énergie 394 kcal\nSucres 22 g\nSel 0,4 g"))
        XCTAssertNil(LabelText.nutriments("Énergie 39 kcal\nSucres 22 g"), "22 g de sucre font plus que 39 kcal : mal lu")
        XCTAssertNil(LabelText.nutriments("Sucres 80 g\nProtéines 60 g"), "plus de 100 g pour 100 g")
    }

    func testEstimateNeedsThreeRealProductsAndIsAlwaysMarked() throws {
        let similar = [rated("1", sugars: 4), rated("2", sugars: 12), rated("3", sugars: 20)]
        XCTAssertNil(ProductEstimate.make(key: "k", basis: "yogurts", from: Array(similar.prefix(2))))
        let e = try XCTUnwrap(ProductEstimate.make(key: "k", basis: "yogurts", from: similar))
        XCTAssertEqual(e.value, ProductScore.evaluate(similar[1]).value, "la médiane")
        var empty = CatalogProduct(barcode: "9", source: .food, name: "Yaourt")
        XCTAssertNil(ProductScore.evaluate(empty).value)
        empty.estimate = e
        let r = ProductScore.evaluate(empty)
        XCTAssertEqual(r.value, e.value)
        XCTAssertTrue(r.estimated); XCTAssertTrue(r.provisional); XCTAssertEqual(r.confidence?.level, .low)
        XCTAssertNil(ProductEstimate.make(key: "k", basis: "b", from: [empty, empty, empty]), "une estimation ne sert jamais à en faire une autre")
    }

    /// Le sel seul manque: les valeurs connues du produit comptent, pas la note des autres.
    func testKnownValuesAreKeptInAnEstimate() throws {
        let e = try XCTUnwrap(ProductEstimate.make(key: "k", basis: "yogurts", from: [rated("1", sugars: 4), rated("2", sugars: 4), rated("3", sugars: 4)]))
        var sweet = rated("9", sugars: 45); sweet.nutriments.salt = nil
        XCTAssertNil(ProductScore.evaluate(sweet).value)
        sweet.estimate = e
        let r = ProductScore.evaluate(sweet)
        XCTAssertTrue(r.estimated)
        XCTAssertLessThan(r.value!, e.value)
        XCTAssertTrue(r.confidence!.reason.contains("sel"))
    }

    /// Un medicament depose dans une autre base se note comme un medicament, jamais comme
    /// un cosmetique ou un aliment.
    func testAMedicineInAnotherBaseUsesTheMedicineMethod() {
        for (code, name, source) in [("6118000041252", "Doliprane vitamine C", CatalogProduct.Source.beauty), ("3400935955838", "Comprimés", .beauty),
                                     ("5013092003939", "Ibuprofen", .food)] {
            let p = CatalogProduct(barcode: code, source: source, name: name)
            XCTAssertEqual(ProductScore.evaluate(p).method, ProductScore.medicineMethod, name)
        }
        XCTAssertFalse(rated("3017620422003", sugars: 4).isMedicine)
    }

    func testSupplementFiledUnderCosmeticsIsASupplement() {
        var p = CatalogProduct(barcode: "1", source: .beauty, name: "Magnésium Bisglycinate 300 mg"); p.ingredientsText = "bisglycinate de magnésium"
        XCTAssertEqual(ProductScore.evaluate(p).method, "Compléments")
        p.name = "Déodorant Magnesium Protect 48h"
        XCTAssertTrue(p.isCosmetic)
    }

    func testPetWithoutSpeciesTakesTheLowerScore() {
        var p = CatalogProduct(barcode: "1", source: .pet, name: "Bouchées"); p.ingredientsText = "Poulet 60 %, riz, minéraux"
        let r = ProductScore.evaluate(p)
        XCTAssertTrue(r.provisional)
        let each = PetLabel.Species.allCases.compactMap { sp -> Int? in
            var q = p; q.petFacts = .init(userSpecies: sp); return ProductScore.evaluate(q).value
        }
        XCTAssertEqual(r.value, each.min())
    }

    /// Fiche reelle 3560071414443: un titre colle devant le premier ingredient.
    func testLabelHeadingIsNotAnIngredient() {
        XCTAssertEqual(ProductScore.inciTokens("Ingrédients (dont ALLERGENES) Aqua, Glycerin").first, "aqua")
        XCTAssertEqual(ProductScore.inciTokens("Aqua\nGlycerin\nCoco-Betaine"), ["aqua", "glycerin", "coco-betaine"])
        XCTAssertEqual(ProductScore.inciTokens("Aqua, Sodium\nLaureth Sulfate, Glycerin"), ["aqua", "sodium laureth sulfate", "glycerin"])
    }

    /// Le lien de la recherche (400 px) mene a la photo entiere.
    func testSearchResultCarriesItsLabelPhotos() throws {
        let item = try JSONDecoder().decode(OFFItem.self, from: Data(#"{"code":"1","product_name":"X","image_ingredients_url":"https://i.org/ingredients_fr.7.400.jpg","serving_size":"1 comprimé (2 g)","nutriments":{"zinc_100g":0.5}}"#.utf8))
        let p = try XCTUnwrap(item.product(fallbackCode: "1", source: .food))
        XCTAssertEqual(p.labelPhotos?.first?.url.absoluteString, "https://i.org/ingredients_fr.7.full.jpg")
        XCTAssertEqual(ProductCompletion.wanted(p), [.ingredients])
        XCTAssertEqual(try XCTUnwrap(p.micros?["zinc"]), 0.01, accuracy: 1e-9)
    }
}

@MainActor
final class YukoSavedProductsTests: XCTestCase {
    private var dir: URL!
    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("yukosaved-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [StubURLProtocol.self]
        ProductCatalog.session = URLSession(configuration: c)
        StubURLProtocol.routes = []; StubURLProtocol.failWith = nil; StubURLProtocol.requested = []
        ProductCache.directory = dir.appendingPathComponent("cache")
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    private func empty(_ code: String, age: TimeInterval) -> CatalogProduct {
        var p = CatalogProduct(barcode: code, source: .food, name: "P\(code)")
        p.fetchedAt = Date().addingTimeInterval(-age)
        return p
    }

    /// Un produit scanne quand sa fiche etait vide gagne sa note quand la base est completee.
    func testSavedUnscoredProductsAreReadAgain() async throws {
        await CatalogBudget.shared.reset()
        let store = ProductStore(directory: dir)
        try store.record(empty("20000001", age: 3 * 86_400))
        try store.recordScan(empty("20000001", age: 3 * 86_400), via: .camera, at: Date(timeIntervalSince1970: 100))
        try store.record(empty("20000002", age: 60))
        XCTAssertEqual(store.needingRefresh().map(\.barcode), ["20000001"], "une fiche lue il y a une minute attend")
        StubURLProtocol.routes = [("product/20000001", 200, Data(#"{"product":{"code":"20000001","product_type":"food","product_name":"Muesli","ingredients_text":"Avoine","nutriments":{"energy-kcal_100g":370,"sugars_100g":8,"saturated-fat_100g":1,"salt_100g":0.02}}}"#.utf8))]
        await store.refreshUnscored()
        let reloaded = ProductStore(directory: dir)
        XCTAssertNotNil(reloaded.history.first { $0.barcode == "20000001" }.flatMap { ProductScore.evaluate($0).value })
        XCTAssertNotNil(ProductScore.evaluate(reloaded.scans[0].product).value)
        XCTAssertEqual(reloaded.scans[0].scannedAt, Date(timeIntervalSince1970: 100), "la date du scan ne bouge pas")
        XCTAssertEqual(reloaded.history.map(\.barcode), ["20000002", "20000001"], "l'ordre ne bouge pas")
        XCTAssertTrue(store.needingRefresh().isEmpty)
    }

    func testOutageOrEmptiedRecordNeverReplacesAGoodOne() async throws {
        await CatalogBudget.shared.reset()
        let store = ProductStore(directory: dir)
        var good = empty("20000003", age: 0)
        good.ingredientsText = "lait"; good.nutriments = .init(energyKcal: 60, sugars: 4, saturatedFat: 1, salt: 0.1)
        try store.record(good)
        try store.replaceSaved(empty("20000003", age: 0))
        XCTAssertNotNil(ProductScore.evaluate(store.history[0]).value)
        try store.record(empty("20000004", age: 3 * 86_400))
        StubURLProtocol.failWith = URLError(.notConnectedToInternet)
        await store.refreshUnscored()
        XCTAssertEqual(store.history.map(\.barcode), ["20000004", "20000003"])
    }

    /// Liste et valeurs photographiees: elles s'ajoutent, se retirent separement, et un
    /// ancien fichier (sans valeurs) se lit toujours.
    func testNutritionEnrichmentFillsHolesOnly() throws {
        try Data(#"[{"barcode":"9","ingredientsText":"Avoine","addedAt":"2026-10-01T10:00:00Z"}]"#.utf8).write(to: dir.appendingPathComponent("enrichments.json"))
        let store = ProductStore(directory: dir)
        XCTAssertTrue(store.loadProblems.isEmpty)
        var p = CatalogProduct(barcode: "9", source: .food, name: "Flocons")
        p.nutriments.sugars = 1
        try store.enrich(barcode: "9", nutriments: .init(energyKcal: 370, sugars: 50, saturatedFat: 1, salt: 0.02))
        let shown = ProductStore(directory: dir).enriched(p)
        XCTAssertEqual(shown.ingredientsText, "Avoine"); XCTAssertEqual(shown.nutriments.energyKcal, 370)
        XCTAssertEqual(shown.nutriments.sugars, 1, "la base garde la main")
        XCTAssertNotNil(ProductScore.evaluate(shown).value)
        XCTAssertFalse(ProductScore.evaluate(shown).provisional)
        try store.removeNutritionEnrichment(barcode: "9")
        XCTAssertNil(store.enriched(p).nutriments.energyKcal)
        XCTAssertEqual(store.enriched(p).ingredientsText, "Avoine")
        try store.removeEnrichment(barcode: "9")
        XCTAssertTrue(ProductStore(directory: dir).enrichments.isEmpty)
    }

    /// Ordre: base, saisie, photo lue. Une photo lue ne remplace jamais ce que tu as saisi.
    func testAutomaticReadingComesAfterYourOwnData() throws {
        let store = ProductStore(directory: dir)
        var p = CatalogProduct(barcode: "9", source: .food, name: "Flocons")
        p.nutriments = .init(energyKcal: 370, sugars: 1, saturatedFat: 1, salt: 0.02)
        store.saveAutoLabel(.init(barcode: "9", ingredientsText: "Avoine, nitrite de sodium", nutriments: nil, readAt: Date()))
        let auto = ProductStore(directory: dir).enriched(p)
        XCTAssertEqual(auto.autoRead, true)
        XCTAssertEqual(ProductScore.evaluate(auto).confidence?.level, .medium)
        XCTAssertLessThanOrEqual(ProductScore.evaluate(auto).value!, 49, "le nitrite lu sur la photo compte")
        try store.enrich(barcode: "9", ingredientsText: "Avoine")
        XCTAssertEqual(store.enriched(p).ingredientsText, "Avoine")
        XCTAssertNil(store.enriched(p).autoRead)
    }

    /// Fiche vide de bout en bout: aucune photo, donc des yaourts semblables.
    func testEmptyRecordGetsAnEstimateFromItsCategory() async throws {
        await CatalogBudget.shared.reset()
        let list = (1...4).map { #"{"code":"\#($0)","product_type":"food","product_name":"Y\#($0)","categories_tags":["en:yogurts"],"ingredients_text":"lait","nutriments":{"energy-kcal_100g":60,"sugars_100g":\#($0),"saturated-fat_100g":1,"salt_100g":0.1}}"# }
        StubURLProtocol.routes = [("search.pl", 200, Data(#"{"count":4,"products":[\#(list.joined(separator: ","))]}"#.utf8))]
        let store = ProductStore(directory: dir)
        var p = CatalogProduct(barcode: "99", source: .food, name: "Sans données"); p.categories = ["en:dairies", "en:yogurts"]
        await ProductCompleter(store: store).complete(p)
        XCTAssertTrue(ProductScore.evaluate(store.enriched(p)).estimated)
        XCTAssertTrue(StubURLProtocol.requested.contains { $0.absoluteString.removingPercentEncoding?.contains("en:yogurts") == true })
        // Une deuxieme fiche de la meme categorie ne redemande rien.
        let before = StubURLProtocol.requested.count
        var other = p; other = CatalogProduct(barcode: "98", source: .food, name: "Autre"); other.categories = ["en:yogurts"]
        XCTAssertNotNil(ProductScore.evaluate(store.enriched(other)).value)
        XCTAssertEqual(StubURLProtocol.requested.count, before)
    }
}
