import Foundation
import SQLite3

// MARK: - Tous les cosmetiques connus, dans l'app
//
// Demande de Theo (27 dec. 2026): "tous les cosmétiques doivent apparaître". Trois raisons
// faisaient qu'un cosmetique connu n'apparaissait pas:
//   1. un tiers des fiches d'Open Beauty Facts n'a PAS DE NOM: la recherche les cachait;
//   2. environ 1 500 cosmetiques, dont des tres achetes (Signal, Nivea Sun...), ne sont ni dans la recherche ni dans
//      le fichier d'Open Beauty Facts, seulement dans l'index alimentaire;
//   3. la base refuse apres quelques requetes, et ne repond pas hors ligne.
// `cosmetics.sqlite` les contient tous (`tools/cosmetics/build_index.py`). Rien n'est charge en
// memoire: SQLite lit le fichier de l'app, en lecture seule.

final class CosmeticIndex: @unchecked Sendable {
    static let shared = CosmeticIndex(url: Bundle.main.url(forResource: "cosmetics", withExtension: "sqlite"))
    /// Remplacable dans les tests.
    nonisolated(unsafe) static var current: CosmeticIndex = .shared
    static let empty = CosmeticIndex(url: nil)

    private var db: OpaquePointer?
    private let queue = DispatchQueue(label: "lifeos.yuko.cosmetics")
    /// Jour du fichier et nombre de fiches.
    private(set) var day = Date.distantPast
    private(set) var total = 0

    init(url: URL?) {
        guard let url else { return }
        // immutable: le dossier de l'app est en lecture seule, SQLite ne doit pas y chercher de journal.
        let path = "file:\(url.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? url.path)?immutable=1"
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else {
            AppLog.data.error("Yuko: base des cosmétiques illisible")
            sqlite3_close(db); db = nil
            return
        }
        run("SELECT day, total FROM info", []) { s in
            let f = DateFormatter(); f.locale = .init(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
            day = f.date(from: Self.text(s, 0)) ?? .distantPast
            total = Int(sqlite3_column_int(s, 1))
        }
    }
    deinit { sqlite3_close(db) }

    func product(barcode: String) -> CatalogProduct? { query("WHERE code = ?1", [barcode]).first }

    /// Tous les mots tapes, au debut d'un mot du nom, de la marque, du rayon ou du texte de la
    /// photo. Le nom d'abord, puis les produits vendus en France, puis ceux qui ont leur liste.
    func search(_ q: String, limit: Int, offset: Int = 0) -> [CatalogProduct] {
        let typed: [Substring] = PetLabel.fold(q).split { (c: Character) in !(c.isASCII && (c.isLetter || c.isNumber)) }
        let words: [String] = typed.filter { $0.count >= 2 }.prefix(6).map { (w: Substring) -> String in
            w.count > 3 && w.hasSuffix("s") ? String(w.dropLast()) : String(w)
        }
        guard !words.isEmpty else { return [] }
        let numbers: [Int] = Array(1...words.count)
        let all: String = numbers.map { "hay LIKE ?\($0)" }.joined(separator: " AND ")
        let first: String = numbers.map { "(instr(substr(hay, 1, length(name) + length(brand) + 3), trim(?\($0), '%')) > 0)" }.joined(separator: " + ")
        return query("WHERE \(all) ORDER BY \(first) DESC, rank DESC, scans DESC, code LIMIT \(limit) OFFSET \(offset)",
                     words.map { "% \($0)%" })
    }

    /// La liste entiere, sans recherche: vendus en France et les plus scannes d'abord.
    func browse(limit: Int, offset: Int) -> [CatalogProduct] {
        query("ORDER BY rank DESC, scans DESC, code LIMIT \(limit) OFFSET \(offset)", [])
    }

    /// Produits du meme rayon (sinon du meme nom) avec leur liste, pour une note estimee.
    func similar(query q: String, category: String?, limit: Int) -> [CatalogProduct] {
        guard let category else { return search(q, limit: limit * 3).filter { $0.ingredientsText != nil }.prefix(limit).map { $0 } }
        return query("WHERE ingredients != '' AND (',' || categories || ',') LIKE ?1 ORDER BY (flags & 1) DESC, scans DESC, code LIMIT \(limit)", ["%,\(category),%"])
    }

    // MARK: Lecture

    private func query(_ tail: String, _ args: [String]) -> [CatalogProduct] {
        var out: [CatalogProduct] = []
        run("SELECT code, name, brand, quantity, categories, flags, front, label, modified, ingredients FROM item \(tail)", args) { out.append(product($0)) }
        return out
    }

    private func run(_ sql: String, _ args: [String], _ row: (OpaquePointer) -> Void) {
        queue.sync {
            var s: OpaquePointer?
            guard let db, sqlite3_prepare_v2(db, sql, -1, &s, nil) == SQLITE_OK, let s else { return }
            defer { sqlite3_finalize(s) }
            let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            for (i, a) in args.enumerated() { sqlite3_bind_text(s, Int32(i + 1), a, -1, copy) }
            while sqlite3_step(s) == SQLITE_ROW { row(s) }
        }
    }

    private static func text(_ s: OpaquePointer, _ i: Int32) -> String { sqlite3_column_text(s, i).map { String(cString: $0) } ?? "" }

    private func product(_ s: OpaquePointer) -> CatalogProduct {
        func t(_ i: Int32) -> String? { let v = Self.text(s, i); return v.isEmpty ? nil : v }
        let code = Self.text(s, 0), flags = sqlite3_column_int(s, 5)
        var p = CatalogProduct(barcode: code, source: .beauty, name: Self.text(s, 1))
        p.brand = t(2); p.quantity = t(3)
        p.categories = t(4)?.components(separatedBy: ",") ?? []
        p.ingredientsText = t(9)
        if flags & 1 != 0 { p.countries = ["en:france"] }
        if flags & 2 != 0 { p.localNote = "Nom lu automatiquement sur la photo : à vérifier." }
        if let f = t(6) { p.imageURL = Self.image(f, code, "400"); p.imageSmallURL = Self.image(f, code, "200") }
        if let l = t(7), let u = Self.image(l, code, "full") {
            p.labelPhotos = [.init(kind: .ingredients, lang: String(l.split(separator: "_").last?.prefix(2) ?? ""), url: u, uploaded: nil)]
        }
        let modified = sqlite3_column_int64(s, 8)
        if modified > 0 { p.lastModified = Date(timeIntervalSince1970: Double(modified)) }
        p.fetchedAt = day
        return p
    }

    /// "front_fr.5" -> lien complet; un lien deja complet change seulement de taille.
    static func image(_ key: String, _ code: String, _ size: String) -> URL? {
        if key.hasPrefix("http") { return URL(string: key.replacingOccurrences(of: ".400.jpg", with: ".\(size).jpg")) }
        let c = Array(String(repeating: "0", count: max(0, 13 - code.count)) + code)
        let path = [String(c[0..<3]), String(c[3..<6]), String(c[6..<9]), String(c[9...])].joined(separator: "/")
        return URL(string: "https://images.openbeautyfacts.org/images/products/\(path)/\(key).\(size).jpg")
    }
}
