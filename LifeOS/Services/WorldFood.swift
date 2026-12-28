import Foundation
import SQLite3

/// Les aliments les plus scannes du monde, dans l'app: en voyage le reseau est coupe ou cher, et
/// un scan doit quand meme donner une note. Fabrique par `tools/worldpack/build_pack.py`
/// (Open Food Facts, licence ODbL). Seulement ce que la note utilise: la liste d'ingredients
/// arrive avec le reseau.
final class WorldFood: @unchecked Sendable {
    static let shared = WorldFood(url: Bundle.main.url(forResource: "worldfood", withExtension: "sqlite"))
    /// Remplacable dans les tests.
    nonisolated(unsafe) static var current: WorldFood = .shared
    static let empty = WorldFood(url: nil)

    private var db: OpaquePointer?
    private let queue = DispatchQueue(label: "lifeos.yuko.worldfood")
    private var tags: [Int: String] = [:]
    private(set) var day = Date.distantPast
    private(set) var total = 0

    init(url: URL?) {
        guard let url else { return }
        let path = "file:\(url.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? url.path)?immutable=1"
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else {
            AppLog.data.error("Yuko: base mondiale illisible")
            sqlite3_close(db); db = nil
            return
        }
        run("SELECT day, total FROM info") { s in
            let f = DateFormatter(); f.locale = .init(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
            day = f.date(from: Self.text(s, 0) ?? "") ?? .distantPast
            total = Int(sqlite3_column_int(s, 1))
        }
        run("SELECT id, name FROM tag") { s in tags[Int(sqlite3_column_int(s, 0))] = Self.text(s, 1) }
    }
    deinit { sqlite3_close(db) }

    func product(barcode: String) -> CatalogProduct? {
        guard let code = Int64(barcode) else { return nil }
        var out: CatalogProduct?
        run("\(Self.columns) WHERE code = ?1", code) { s in
            // "0123" et "123" sont le meme nombre, pas le meme code: EAN-8 contre EAN-13.
            if (Int(sqlite3_column_int(s, 0)) > 8) == (barcode.count > 8) { out = read(s, barcode) }
        }
        return out
    }

    /// Recherche hors ligne: tous les mots dans le nom ou la marque.
    func search(_ q: String, limit: Int, offset: Int) -> [CatalogProduct] {
        let words = q.split(separator: " ").prefix(5).map { $0.filter { $0.isLetter || $0.isNumber } }.filter { $0.count >= 2 }
        guard !words.isEmpty else { return [] }
        // Lettres et chiffres seulement: rien a echapper.
        let tests = words.map { "(food.name || ' ' || ifnull(brand.name, '')) LIKE '%\($0)%'" }.joined(separator: " AND ")
        var out: [CatalogProduct] = []
        run("\(Self.columns) WHERE \(tests) LIMIT \(limit) OFFSET \(offset)") { s in
            let code = String(sqlite3_column_int64(s, 10)), digits = Int(sqlite3_column_int(s, 0))
            out.append(read(s, String(repeating: "0", count: max(0, digits - code.count)) + code))
        }
        return out
    }

    private static let columns = "SELECT digits, food.name, brand.name, tags, additives, grade, points, nova, flags, n, code FROM food LEFT JOIN brand ON brand.id = food.brand"

    private func read(_ s: OpaquePointer, _ barcode: String) -> CatalogProduct {
        var p = CatalogProduct(barcode: barcode, source: .food, name: Self.text(s, 1) ?? CatalogProduct.unnamed)
        p.brand = Self.text(s, 2)
        p.categories = (Self.text(s, 3) ?? "").split(separator: " ").compactMap { Int($0).flatMap { tags[$0] } }
        p.additives = (Self.text(s, 4) ?? "").split(separator: ",").map { "en:\($0)" }
        p.nutriscoreGrade = Self.text(s, 5)
        if sqlite3_column_type(s, 6) != SQLITE_NULL { p.nutriscoreScore = Int(sqlite3_column_int(s, 6)) }
        if sqlite3_column_type(s, 7) != SQLITE_NULL { p.novaGroup = Int(sqlite3_column_int(s, 7)) }
        let flags = sqlite3_column_int(s, 8)
        p.additivesKnown = flags & 1 != 0
        if flags & 2 != 0 { p.labels = ["en:organic"] }
        if let raw = sqlite3_column_blob(s, 9), sqlite3_column_bytes(s, 9) == 16 {
            let v = (0..<8).map { i -> Double? in
                let u = UInt16(littleEndian: raw.loadUnaligned(fromByteOffset: i * 2, as: UInt16.self))
                return u == .max ? nil : Double(u) / (i == 0 ? 1 : 100)
            }
            p.nutriments = .init(energyKcal: v[0], proteins: v[6], carbohydrates: v[3], sugars: v[4], fat: v[1], saturatedFat: v[2], fiber: v[5], salt: v[7])
        }
        p.fetchedAt = day
        p.localNote = "Fiche courte gardée dans l'app : la liste d'ingrédients arrive avec le réseau."
        return p
    }

    private func run(_ sql: String, _ code: Int64? = nil, _ row: (OpaquePointer) -> Void) {
        queue.sync {
            var s: OpaquePointer?
            guard let db, sqlite3_prepare_v2(db, sql, -1, &s, nil) == SQLITE_OK, let s else { return }
            defer { sqlite3_finalize(s) }
            if let code { sqlite3_bind_int64(s, 1, code) }
            while sqlite3_step(s) == SQLITE_ROW { row(s) }
        }
    }

    private static func text(_ s: OpaquePointer, _ i: Int32) -> String? {
        sqlite3_column_text(s, i).map { String(cString: $0) }.flatMap { $0.isEmpty ? nil : $0 }
    }
}
