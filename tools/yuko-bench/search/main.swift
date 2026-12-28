// Banc de RECHERCHE Yuko: le vrai code de l'app, sur les bases en direct.
// Lance par ../search.sh. Ecrit une ligne par produit, puis le total par recherche.
import Foundation

let config = URLSessionConfiguration.ephemeral
config.timeoutIntervalForRequest = 12
config.httpAdditionalHeaders = ["User-Agent": "ProductApp - iOS - 1.0"]
ProductCatalog.session = URLSession(configuration: config)
ProductCache.directory = FileManager.default.temporaryDirectory.appendingPathComponent("yuko-bench-\(UUID())", isDirectory: true)

// Tirage de medicaments vendus: note mediane par forme (`MedicineCatalog.formMedians`).
if CommandLine.arguments[1] == "--medicines" {
    let n = CommandLine.arguments.count > 2 ? Int(CommandLine.arguments[2]) ?? 300 : 300
    let pool = MedicineCatalog.index.records.filter { $0.marketed && $0.hasDocument }
    let sample = stride(from: 0, to: pool.count, by: max(1, pool.count / n)).map { pool[$0] }
    var values: [String: [Double]] = [:], empty = 0, down = 0
    for start in stride(from: 0, to: sample.count, by: 6) {
        await withTaskGroup(of: (MedicineIndex.Record, ProductCatalog.Lookup).self) { g in
            for r in sample[start..<min(start + 6, sample.count)] { g.addTask { (r, await MedicineCatalog.load(r).0) } }
            for await (r, l) in g {
                guard case .found(let p) = l else { down += 1; continue }
                guard let v = ProductScore.evaluate(p).value else { empty += 1; print("  sans liste : \(r.cis) \(r.name)"); continue }
                values[MedicineIndex.family(r.form), default: []].append(Double(v)); values["", default: []].append(Double(v))
                if v < 45 || Int(r.cis)! % 12 == 0 { print("  \(v) \(r.name.prefix(60)) : \(ProductScore.evaluate(p).flags.map(\.name).joined(separator: ", "))") }
            }
        }
    }
    for (form, v) in values.sorted(by: { $0.value.count > $1.value.count }) { print("\(form.isEmpty ? "TOUTES" : form) : mediane \(Int(ProductEstimate.median(v)!)) sur \(v.count), de \(Int(v.min()!)) a \(Int(v.max()!))") }
    print("sans liste \(empty), pannes \(down)")
    exit(0)
}

// Un scan complet, comme dans l'app, avec le detail de la note.
if CommandLine.arguments[1] == "--codes" {
    for code in CommandLine.arguments[2].split(separator: ",").map(String.init) {
        let t = Date(); let (r, trace) = await ProductCatalog.lookup(barcode: code)
        guard case .found(let p) = r else { print("\(code) : \(r) \(trace.summary)"); continue }
        let s = ProductScore.evaluate(p)
        print("\(code) \(p.name) [\(p.brand ?? "-")] : \(s.value.map(String.init) ?? "sans note")\(s.estimated ? " estimée" : s.provisional ? " provisoire" : "") · \(s.method) · photo \(p.imageURL?.host ?? "aucune") · \(String(format: "%.1f", Date().timeIntervalSince(t))) s")
        for c in s.components { print("     \(c.name) \(c.points.map { "\(Int($0))" } ?? "?")/\(Int(c.max)) : \(c.details.joined(separator: " ; ").prefix(230))") }
    }
    exit(0)
}

// Notes du catalogue des magasins (`tools/worldshops/build.py`): un fichier sur `step`.
if CommandLine.arguments[1] == "--catalog" {
    let dir = CommandLine.arguments[2], step = CommandLine.arguments.count > 3 ? Int(CommandLine.arguments[3])! : 60
    let only = CommandLine.arguments.count > 4 ? CommandLine.arguments[4] : nil
    var values: [String: [Double]] = [:], none: [String: Int] = [:], n = 0
    for i in stride(from: 0, to: 8192, by: step) {
        guard let d = FileManager.default.contents(atPath: "\(dir)/c/\(i).json"), let o = try? JSONSerialization.jsonObject(with: d) as? [String: [Any]] else { continue }
        for (code, r) in o {
            func s(_ k: Int) -> String? { r.count > k ? r[k] as? String : nil }
            let nut = (r.count > 5 ? r[5] as? [Any] : nil)?.map { $0 as? Double }
            let kind = s(2) ?? "food"
            if let only, only != kind { continue }
            let v = nut.map { ProductServer.Reply.Values(kcal: $0[0], fat: $0[1], saturatedFat: $0[2], carbohydrates: $0[3], sugars: $0[4], salt: $0[5], proteins: $0[6], fiber: $0[7]) }
            let reply = ProductServer.Reply(status: "found", name: s(0), brand: s(1), kind: kind, category: s(10), ingredients: s(4), source: s(6), nutriments: v, image: s(3), country: s(7), from: s(11),
                                            actives: r.count > 8 ? r[8] as? [String] : nil, micros: r.count > 9 ? r[9] as? [String: Double] : nil)
            guard let p = ShopCatalog.product(from: reply, code: code) else { continue }
            let e = ProductScore.evaluate(p); n += 1
            if let v = e.value { values["\(kind) / \(e.method)", default: []].append(Double(v)) } else { none["\(kind) / \(e.method)", default: 0] += 1 }
            if only != nil, n % 25 == 0 { print("  \(e.value.map(String.init) ?? "-") \(p.name.prefix(60)) | \(e.flags.map(\.name).joined(separator: ", ")) | \((p.ingredientsText ?? "").prefix(70))") }
        }
    }
    for (k, v) in values.sorted(by: { $0.value.count > $1.value.count }) { let s = v.sorted(); print("\(k) : mediane \(Int(ProductEstimate.median(v)!)) sur \(v.count), quartiles \(Int(s[s.count / 4]))-\(Int(s[s.count * 3 / 4])), sans note \(none[k] ?? 0)") }
    for (k, v) in none where values[k] == nil { print("\(k) : aucune note sur \(v)") }
    print("\(n) fiches"); exit(0)
}

let store = ProductStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("yuko-bench-store-\(UUID())", isDirectory: true))
let completer = ProductCompleter(store: store)
let top = 10
var seen = 0, scored = 0, provisional = 0, estimated = 0, readFromPhoto = 0
for q in CommandLine.arguments[1].split(separator: ",").map(String.init) {
    let start = Date()
    guard case .results(let items, _) = await ProductCatalog.search(q, kind: .all) else {
        print("## \(q) : panne de la recherche"); continue
    }
    var here = 0
    for p in items.prefix(top) {
        var shown = p
        if p.isSummary == true {
            while !(await CatalogBudget.shared.take()) { try? await Task.sleep(for: .seconds(2)) }
            if case .found(let full) = await ProductCatalog.complete(p).0 { shown = full }
        }
        if ProductScore.evaluate(shown).value == nil || ProductScore.evaluate(shown).provisional { await completer.complete(shown) }
        shown = store.enriched(shown)
        let r = ProductScore.evaluate(shown)
        seen += 1
        if r.value != nil { scored += 1; here += 1 }
        if r.estimated { estimated += 1 } else if r.provisional { provisional += 1 }
        if shown.autoRead == true { readFromPhoto += 1 }
        let kind = (r.estimated ? " estimée" : r.provisional ? " provisoire" : "") + (shown.autoRead == true ? " (photo lue)" : "") + " · " + r.method
        let note = r.value.map { "\($0)\(kind)" } ?? "sans note (\(r.missing.joined(separator: ", ")))"
        print("  \(shown.barcode) \(shown.name.prefix(36)) : \(note)")
    }
    print("## \(q) : \(here) notés sur \(min(top, items.count)), \(String(format: "%.1f", Date().timeIntervalSince(start))) s")
}
print("TOTAL : \(scored) notés sur \(seen), dont \(provisional) provisoires et \(estimated) estimés ; \(readFromPhoto) photos lues")
