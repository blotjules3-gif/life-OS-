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
