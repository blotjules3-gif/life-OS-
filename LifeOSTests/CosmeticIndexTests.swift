import XCTest
import SQLite3
@testable import LifeOS

/// "Tous les cosmétiques doivent apparaître" (demande du 27 dec. 2026).
final class CosmeticIndexTests: XCTestCase {

    private var file: URL!

    override func setUp() {
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [StubURLProtocol.self]
        ProductCatalog.session = URLSession(configuration: c)
        WorldFood.current = .empty
        StubURLProtocol.routes = []; StubURLProtocol.failWith = nil; StubURLProtocol.requested = []
        ProductCache.directory = FileManager.default.temporaryDirectory.appendingPathComponent("cos-\(UUID())")
        file = FileManager.default.temporaryDirectory.appendingPathComponent("cos-\(UUID()).sqlite")
        var db: OpaquePointer?
        sqlite3_open(file.path, &db)
        // Memes colonnes que tools/cosmetics/build_index.py.
        var sql = """
        CREATE TABLE info(day TEXT, total INTEGER); INSERT INTO info VALUES('2026-12-27', 6);
        CREATE TABLE item(code TEXT PRIMARY KEY, name TEXT, brand TEXT, quantity TEXT, categories TEXT, flags INTEGER, scans INTEGER,
                          front TEXT, label TEXT, hay TEXT, modified INTEGER, rank INTEGER, ingredients TEXT) WITHOUT ROWID;
        INSERT INTO item VALUES('3014230002076','Signal Dentifrice Protection Caries','Signal','75 ml','en:toothpastes',1,9,'front_fr.5','ingredients_fr.7',' signal dentifrice protection caries signal toothpastes',1730953736,14,'aqua, glycerin, sodium fluoride, parfum');
        INSERT INTO item VALUES('4005900000001','Nivea Creme','Nivea','','',0,50,'','',' nivea creme nivea',0,6,'aqua, glycerin, parfum');
        INSERT INTO item VALUES('4005900000002','Nivea Soft','Nivea','','',1,2,'','ingredients_fr.3',' nivea soft nivea',0,12,'');
        INSERT INTO item VALUES('4005900000003','NIVEA MEN DEODORANT','','','',3,1,'front_fr.4','',' nivea men deodorant aluminium',0,9,'');
        INSERT INTO item VALUES('06196345','Repair','Elseve','','en:shampoos',0,4,'front_hr.4','',' repair elseve shampoos shampoing shampooing',0,6,'aqua');
        INSERT INTO item VALUES('4005900000004','Cosmétique sans nom','','','',5,99,'front_fr.9','',' ',0,1,'');
        """
        sqlite3_exec(db, sql, nil, nil, nil); sql = ""
        sqlite3_close(db)
        CosmeticIndex.current = CosmeticIndex(url: file)
    }
    override func tearDown() { WorldFood.current = .shared;
        CosmeticIndex.current = .shared
        ProductCache.clear()
        try? FileManager.default.removeItem(at: file)
    }

    func testScanWorksOffline() async {
        StubURLProtocol.failWith = URLError(.notConnectedToInternet)
        guard case .found(let p) = await ProductCatalog.product(barcode: "3014230002076") else { return XCTFail() }
        XCTAssertEqual(p.name, "Signal Dentifrice Protection Caries")
        XCTAssertNotNil(ProductScore.evaluate(p).value)
        XCTAssertTrue(StubURLProtocol.requested.isEmpty)
        XCTAssertEqual(p.imageURL?.absoluteString, "https://images.openbeautyfacts.org/images/products/301/423/000/2076/front_fr.5.400.jpg")
        XCTAssertEqual(p.labelPhotos?.first?.lang, "fr")
    }

    /// Sans liste dans l'app: la base peut l'avoir recue depuis; sinon la fiche de l'app reste.
    func testRecordWithoutIngredientsAsksTheBaseThenStays() async {
        StubURLProtocol.routes = [("api/v3/product", 404, Data(#"{"status":"failure"}"#.utf8))]
        guard case .found(let p) = await ProductCatalog.product(barcode: "4005900000002") else { return XCTFail("le cosmétique connu a disparu") }
        XCTAssertEqual(p.name, "Nivea Soft")
        XCTAssertFalse(StubURLProtocol.requested.isEmpty)
    }

    func testSearchFindsNamesBrandsPhotosAndShelves() {
        let i = CosmeticIndex.current
        // Vendu en France d'abord, malgre moins de scans.
        XCTAssertEqual(i.search("nivea", limit: 9).map(\.barcode), ["4005900000002", "4005900000003", "4005900000001"])
        XCTAssertEqual(i.search("Shampoings", limit: 9).map(\.name), ["Repair"], "un nom étranger se trouve en français par son rayon")
        XCTAssertEqual(i.search("aluminium", limit: 9).first?.localNote, "Nom lu automatiquement sur la photo : à vérifier.")
        XCTAssertEqual(i.search("nivea crème", limit: 9).map(\.name), ["Nivea Creme"])
        XCTAssertTrue(i.search("ive", limit: 9).isEmpty, "début de mot seulement")
        XCTAssertTrue(i.search("%", limit: 9).isEmpty)
        XCTAssertEqual(i.search("nivea", limit: 1, offset: 1).first?.barcode, "4005900000003")
    }

    /// Panne ou quota: la recherche de cosmetiques repond quand meme.
    func testSearchSurvivesTheBaseBeingDown() async {
        StubURLProtocol.routes = [("openbeautyfacts", 503, Data())]
        guard case .results(let items, _) = await ProductCatalog.search("nivea", kind: .beauty) else { return XCTFail() }
        XCTAssertEqual(items.count, 3)
    }

    func testNewOnlineRecordsAreAddedOnce() async {
        StubURLProtocol.routes = [("openbeautyfacts", 200, Data(#"{"count":2,"products":[{"code":"4005900000001","product_name":"Nivea Creme"},{"code":"4005909999999","product_name":"Nivea Nouveau","product_type":"beauty"}]}"#.utf8))]
        guard case .results(let items, let more) = await ProductCatalog.search("nivea", kind: .beauty) else { return XCTFail() }
        XCTAssertEqual(items.count, 4)
        XCTAssertFalse(more)
    }

    func testBeautyTabListsEverythingWithoutTyping() async {
        guard case .results(let items, let more) = await ProductCatalog.search("", kind: .beauty) else { return XCTFail() }
        XCTAssertEqual(items.count, 6)
        XCTAssertFalse(more)
        XCTAssertEqual(items.first?.barcode, "3014230002076", "vendu en France, le plus scanné")
        XCTAssertGreaterThan(items.firstIndex { $0.barcode == "4005900000004" }!, 3, "les fiches sans nom à la fin")
        XCTAssertTrue(StubURLProtocol.requested.isEmpty)
        guard case .results(let food, _) = await ProductCatalog.search("", kind: .food) else { return XCTFail() }
        XCTAssertTrue(food.isEmpty)
    }

    /// Des paquets de cigarettes sont dans la base des cosmetiques: "87 estimée" vu au simulateur.
    func testTobaccoIsNeverRatedLikeACosmetic() {
        var p = CatalogProduct(barcode: "1", source: .beauty, name: "Marlboro Red")
        XCTAssertEqual(ProductScore.evaluate(p).value, 0)
        XCTAssertTrue(ProductCompletion.wanted(p).isEmpty)
        p = CatalogProduct(barcode: "2", source: .food, name: "Cigarettes russes")
        XCTAssertNotEqual(ProductScore.evaluate(p).method, "Tabac", "un biscuit")
    }

    func testShortCodeImagePath() {
        XCTAssertEqual(CosmeticIndex.current.product(barcode: "06196345")?.imageURL?.absoluteString,
                       "https://images.openbeautyfacts.org/images/products/000/000/619/6345/front_hr.4.400.jpg")
    }

    func testBundledIndex() {
        let i = CosmeticIndex.shared
        XCTAssertGreaterThan(i.total, 85_000)
        XCTAssertGreaterThan(i.search("nivea", limit: 500).count, 400)
        measure { _ = i.search("shampoing garnier", limit: 25) }
    }
}
