import XCTest
@testable import LifeOS

/// Medicaments notes sur leurs excipients (demande du 27 dec. 2026).
final class MedicineTests: XCTestCase {

    /// Memes huit colonnes que `bdpm_medicines.tsv`.
    private static let tsv = """
    #2026-12-27
    1\tDOLIPRANE 1000 mg, comprimé\tcomprimé\torale\tOPELLA\tc\tPARACÉTAMOL 1000 mg\t35955838
    2\tPARACETAMOL A 1000 mg, comprimé\tcomprimé\torale\tA\tc\tPARACÉTAMOL 1000 mg\t11111111
    3\tPARACETAMOL B 1000 mg, comprimé\tcomprimé\torale\tB\tc\tPARACÉTAMOL 1000 mg\t22222222
    4\tPARACETAMOL C 1000 mg, comprimé\tcomprimé pelliculé\torale\tC\tc\tPARACÉTAMOL 1000 mg\t33333333
    5\tPARAEURO 1000 mg, comprimé\tcomprimé\torale\tE\tce\tPARACÉTAMOL 1000 mg\t44444444
    6\tARNICA BOIRON, granules\tgranules\torale\tBOIRON\tch\tARNICA 5CH\t55555555
    7\tNOVADRUG 5 mg, gélule\tgélule\torale\tN\tce\tNOVASUBSTANCE 5 mg\t66666666
    8\tVIEUXPRANE 500 mg, comprimé\tcomprimé\torale\tV\t\tPARACÉTAMOL 500 mg\t
    """

    override func setUp() {
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [StubURLProtocol.self]
        ProductCatalog.session = URLSession(configuration: c)
        WorldFood.current = .empty
        StubURLProtocol.routes = []; StubURLProtocol.failWith = nil; StubURLProtocol.requested = []
        ProductCache.directory = FileManager.default.temporaryDirectory.appendingPathComponent("med-\(UUID())")
        MedicineCatalog.index = MedicineIndex(tsv: Self.tsv)
    }
    override func tearDown() { WorldFood.current = .shared; ProductCache.clear(); MedicineCatalog.index = .shared }

    private func page(_ excipients: String, sodium: String = "") -> Data {
        Data("""
        <p>\(sodium)</p><p class="AmmAnnexeTitre2"><a name="RcpListeExcipients"><span id='6.1._Liste_des_excipients'>6.1. Liste des excipients</span></a></p>
        <p class=AmmCorpsTexte>\(excipients)</p><p class="AmmAnnexeTitre2"><a name="RcpIncompatibilites"><span id='6.2._Incompatibilités'>6.2.</span></a></p>
        """.utf8)
    }

    private func medicine(_ excipients: String?, form: String = "comprimé", routes: [String] = ["orale"], sodium: Double? = 0) -> CatalogProduct {
        var p = CatalogProduct(barcode: "3400935955838", source: .medicine, name: "M")
        p.medicine = MedicineFacts(cis: "1", form: form, routes: routes, actives: ["X 1 mg"], homeopathic: false, sodiumMg: sodium)
        if let excipients { p.setPhotographedIngredients(excipients) }
        return p
    }

    // MARK: Lecture

    func testScanningABoxGivesAnOfficialScore() async {
        StubURLProtocol.routes = [("medicament/1/extrait", 200, page("Povidone, amidon prégélatinisé, talc.", sodium: "contient moins de 1 mmol (23 mg) de sodium par comprimé"))]
        guard case .found(let p) = await ProductCatalog.product(barcode: "3400935955838") else { return XCTFail() }
        let r = ProductScore.evaluate(p)
        XCTAssertEqual(r.value, 100)
        XCTAssertFalse(r.provisional)
        XCTAssertEqual(p.medicine?.actives, ["PARACÉTAMOL 1000 mg"])
        XCTAssertEqual(r.label, "Excipients simples", "« Excellent » se lirait comme « sans danger »")
        XCTAssertEqual(StubURLProtocol.requested.count, 1)
    }

    /// Le carre DataMatrix des boites: code, date, lot.
    func testDataMatrixOfABox() {
        for raw in ["010340093595583817280600108A1234", "\u{1D}010340093595583817280600108A1234", "]d2010340093595583817280600108A1234"] {
            XCTAssertEqual(Barcode.normalize(raw)?.canonical, "3400935955838", raw)
        }
        // Un vrai EAN qui commence par 01 reste lui-meme.
        XCTAssertEqual(Barcode.normalize("01234567890128")?.canonical, "1234567890128")
    }

    func testOfflineKeepsNameAndActiveSubstance() async {
        StubURLProtocol.failWith = URLError(.notConnectedToInternet)
        guard case .found(let p) = await ProductCatalog.product(barcode: "3400935955838") else { return XCTFail() }
        XCTAssertEqual(p.isSummary, true)
        XCTAssertNil(ProductScore.evaluate(p).value)
        XCTAssertEqual(p.medicine?.actives, ["PARACÉTAMOL 1000 mg"])
    }

    func testSodium() {
        XCTAssertEqual(MedicinePage.sodium("Ce médicament contient 394 mg de sodium par comprimé effervescent"), 394)
        XCTAssertEqual(MedicinePage.sodium("contient moins de 1 mmol (23 mg) de sodium par comprimé"), 0)
        XCTAssertEqual(MedicinePage.sodium("contient 1 017,5 mg de sodium par sachet"), 1017.5)
        XCTAssertNil(MedicinePage.sodium("contient 300 mg de benzoate de sodium par flacon"))
        XCTAssertNil(MedicinePage.sodium("rien"))
    }

    func testPageEncodedTwiceIsRepaired() {
        XCTAssertEqual(MedicinePage.plain("<p>protÃ©ines de lait</p>"), "protéines de lait")
    }

    func testLeafletIsUsedWithoutOfficialSummary() {
        let html = "<p>Les autres composants sont :</p><p>Benzoate de sodium, glycérol.</p><p class=\"AmmAnnexeTitre2\">Aspect</p>"
        XCTAssertEqual(MedicinePage.parse(html).excipients, "Benzoate de sodium, glycérol.")
        XCTAssertNil(MedicinePage.parse("<p>Document indisponible</p>").excipients)
    }

    // MARK: Note

    func testScoreIsTheSumOfItsParts() {
        // E171 (eleve), lactose et saccharose, 394 mg de sodium.
        let r = ProductScore.evaluate(medicine("Lactose monohydraté, saccharose, dioxyde de titane (E171)", sodium: 394))
        XCTAssertEqual(r.components.map(\.points), [40, 20, 0])
        XCTAssertEqual(r.value, 60)
        XCTAssertEqual(r.flags.map(\.name), ["Dioxyde de titane", "Lactose", "Saccharose"])
    }

    func testOfficialSpellingsAreRecognised() {
        let r = ProductScore.evaluate(medicine("Aspartam, butylhydroxyanisole, parahydroxybenzoate de méthyle"))
        XCTAssertEqual(Set(r.flags.map(\.code)), ["E951", "E320", "parabènes"])
        // Noms proches, autres produits.
        XCTAssertTrue(ProductScore.evaluate(medicine("Croscarmellose sodique, alcool polyvinylique, monooléate de sorbitan")).flags.isEmpty)
    }

    func testNoExcipientIsARealAnswer() {
        XCTAssertEqual(ProductScore.evaluate(medicine("Sans objet.", form: "poudre", routes: ["intraveineuse"], sodium: nil)).value, 100)
    }

    func testRouteDecidesWhatCounts() {
        XCTAssertTrue(ProductScore.evaluate(medicine("alcool cétylique, laurilsulfate de sodium")).flags.isEmpty)
        XCTAssertEqual(ProductScore.evaluate(medicine("alcool cétylique, laurilsulfate de sodium", form: "crème", routes: ["cutanée"])).flags.count, 2)
        XCTAssertTrue(ProductScore.evaluate(medicine("lactose", form: "solution", routes: ["sous-cutanée"])).flags.isEmpty)
    }

    // MARK: Sans liste officielle

    func testEuropeanMedicineIsEstimatedFromTheSameSubstance() async {
        StubURLProtocol.routes = [("medicament/1/", 200, page("Talc", sodium: "moins de 1 mmol (23 mg)")), ("medicament/2/", 200, page("Lactose", sodium: "moins de 1 mmol (23 mg)")),
                                  ("medicament/3/", 200, page("Lactose, saccharose", sodium: "moins de 1 mmol (23 mg)")), ("medicament/4/", 200, page("Talc", sodium: "moins de 1 mmol (23 mg)"))]
        var p = MedicineCatalog.index.record(cis: "5")!.product(); p.isSummary = nil
        XCTAssertNil(ProductScore.evaluate(p).value)
        guard case .made(let e) = await ProductCompletion.estimate(p) else { return XCTFail() }
        XCTAssertEqual(e.count, 4)
        p.estimate = e
        let r = ProductScore.evaluate(p)
        XCTAssertEqual(r.value, 98, "médiane de 90, 95, 100, 100")
        XCTAssertTrue(r.estimated)
    }

    func testUnknownSubstanceFallsBackToTheForm() async {
        let p = MedicineCatalog.index.record(cis: "7")!.product()
        guard case .made(let e) = await ProductCompletion.estimate(p) else { return XCTFail() }
        XCTAssertEqual(e.value, MedicineCatalog.formMedians["gelule"]?.value)
        XCTAssertTrue(StubURLProtocol.requested.isEmpty)
    }

    func testHomeopathyIsEstimatedFromItsGranules() async {
        guard case .found(let p) = await MedicineCatalog.load(MedicineCatalog.index.record(cis: "6")!).0 else { return XCTFail() }
        let r = ProductScore.evaluate(p)
        XCTAssertNotNil(r.value)
        XCTAssertTrue(r.estimated && r.provisional)
        XCTAssertTrue(StubURLProtocol.requested.isEmpty)
    }

    // MARK: Recherche et garde-fous

    func testSearch() async {
        XCTAssertEqual(MedicineCatalog.index.search("doliprane 1000", limit: 5).map(\.cis), ["1"])
        XCTAssertEqual(MedicineCatalog.index.search("paracétamol", limit: 9).last?.cis, "8", "plus vendu : en dernier")
        XCTAssertTrue(MedicineCatalog.index.search("arnica", limit: 5, homeopathy: false).isEmpty)
        guard case .results(let items, let more) = await ProductCatalog.search("arnica", kind: .medicine) else { return XCTFail() }
        XCTAssertEqual(items.map(\.name), ["ARNICA BOIRON, granules"])
        XCTAssertFalse(more)
    }

    func testOfficialRecordComesBeforeAContributorOne() async {
        StubURLProtocol.routes = [("openpetfoodfacts", 200, Data(#"{"count":0,"products":[]}"#.utf8)),
                                  ("search.pl", 200, Data(#"{"count":2,"products":[{"code":"6118000040972","product_name":"Doliprane","ingredients_text":"paracetamol"},{"code":"3400935955838","product_name":"doliprane"}]}"#.utf8)),
                                  ("search.openfoodfacts.org", 200, Data(#"{"page_count":1,"hits":[]}"#.utf8))]
        guard case .results(let items, _) = await ProductCatalog.search("doliprane", kind: .all) else { return XCTFail() }
        XCTAssertEqual(items.first?.source, .medicine)
        XCTAssertEqual(items.filter { $0.barcode == "3400935955838" }.count, 1)
    }

    /// Vu au simulateur: la fiche du contributeur, en cache, reprenait la place de l'officielle.
    @MainActor func testCachedContributorRecordNeverReplacesTheOfficialOne() {
        ProductCache.put(CatalogProduct(barcode: "3400935955838", source: .food, name: "Doliprane"))
        let enricher = ProductEnricher()
        let p = MedicineCatalog.index.record(cis: "1")!.product()
        enricher.request(p)
        XCTAssertEqual(enricher.resolved(p).source, .medicine)
    }

    func testNoAlternativeIsProposed() async {
        guard case .none = await ProductCatalog.alternatives(to: medicine("Lactose")) else { return XCTFail() }
        // Seule la lecture lancee par le test d'avant peut encore arriver ici.
        XCTAssertFalse(StubURLProtocol.requested.contains { $0.absoluteString.contains("facts.org") })
    }

    func testBundledIndex() {
        let i = MedicineIndex.shared
        XCTAssertGreaterThan(i.records.count, 15_000)
        XCTAssertEqual(i.record(barcode: "3400935955838")?.name, "DOLIPRANE 1000 mg, comprimé")
    }
}
