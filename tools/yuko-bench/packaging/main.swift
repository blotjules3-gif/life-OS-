// Banc de LECTURE D'EMBALLAGE: les photos d'etiquettes de vrais produits de la base sont lues
// comme si le produit etait inconnu, puis comparees a la fiche. Lance par ../packaging.sh.
import Foundation

setvbuf(stdout, nil, _IOLBF, 0)
let args = CommandLine.arguments
let n = args.count > 1 ? Int(args[1]) ?? 20 : 20
let verbose = args.contains("-v")
let config = URLSessionConfiguration.ephemeral
config.httpAdditionalHeaders = ["User-Agent": "ProductApp - iOS - 1.0"]
ProductCatalog.session = URLSession(configuration: config)

struct Row: Decodable { let code: String; let photos: [URL] }
let rows = try JSONDecoder().decode([Row].self, from: Data(contentsOf: URL(fileURLWithPath: args[2])))
let truth = await ProductCatalog.indexProducts(codes: rows.prefix(n).map(\.code)) ?? [:]

func close(_ a: Double?, _ b: Double?) -> Bool { guard let a, let b else { return false }; return abs(a - b) <= max(0.11, 0.05 * b) }
struct Tally { var ing = 0, kcal = 0, sugars = 0, sat = 0, salt = 0, wrong = 0, scored = 0, near = 0, name = 0, est = 0, estNear = 0 }
var tallies = ["regles": Tally(), "avec IA": Tally()]
var done = 0, seconds = 0.0
if #available(macOS 26.0, *), args.contains("--texte") { AppleLabelReader.withImages = false }
// Photos gardees d'un passage a l'autre: seules les lectures changent.
let cache = FileManager.default.temporaryDirectory.appendingPathComponent("yuko-packaging")
try? FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
func photo(_ u: URL) async -> Data? {
    let f = cache.appendingPathComponent(u.path.replacingOccurrences(of: "/", with: "_"))
    if let d = try? Data(contentsOf: f) { return d }
    guard let (d, _) = try? await ProductCatalog.session.data(from: u) else { return nil }
    try? d.write(to: f)
    return d
}
let slice = rows.prefix(n)
await withTaskGroup(of: Void.self) { g in for u in slice.flatMap(\.photos) { g.addTask { _ = await photo(u) } } }
for row in slice {
    guard let t = truth[row.code] else { continue }
    var photos: [PackagePhoto] = []
    for u in row.photos { if let d = await photo(u), let p = PackagePhoto(data: d, languages: WorldLabels.ocrLanguages(barcode: row.code)) { photos.append(p) } }
    guard photos.count == row.photos.count else { continue }
    done += 1
    let start = Date()
    let ai = await PackageReader.read(photos)
    seconds += Date().timeIntervalSince(start)
    for (label, r) in [("regles", PackageReader.rules(photos)), ("avec IA", ai)] {
        var p = CatalogProduct(barcode: row.code, source: .local, name: r.name ?? "Produit")
        p.categories = t.categories
        if let i = r.ingredients { p.setPhotographedIngredients(i) }
        p.nutriments = r.nutriments ?? .init()
        let a = p.nutriments, b = t.nutriments
        var y = tallies[label]!
        // Additifs surveilles identiques et la moitie des mots de la fiche: bonne liste.
        let watched = { (q: CatalogProduct) in Set(ProductScore.evaluate(q).flags.map(\.code)) }
        if let i = r.ingredients, PackageReader.written(t.ingredientsText ?? "", in: i, share: 0.6), watched(p) == watched(t) { y.ing += 1 }
        for (x, z, k) in [(a.energyKcal, b.energyKcal, \Tally.kcal), (a.sugars, b.sugars, \Tally.sugars), (a.saturatedFat, b.saturatedFat, \Tally.sat), (a.salt, b.salt, \Tally.salt)] {
            if close(x, z) { y[keyPath: k] += 1 } else if x != nil { y.wrong += 1 }
        }
        if r.name != nil { y.name += 1 }
        let mine = ProductScore.evaluate(p).value, theirs = ProductScore.evaluate(t).value
        if mine != nil { y.scored += 1 }
        // Comme dans l'app: les trous sont remplis par des produits semblables.
        var full = mine
        if mine == nil, label == "avec IA", case .made(let e) = await ProductCompletion.estimate(p) { var q = p; q.estimate = e; full = ProductScore.evaluate(q).value }
        if full != nil { y.est += 1 }
        if let full, let theirs, abs(full - theirs) <= 15 { y.estNear += 1 }
        if let mine, let theirs, abs(mine - theirs) <= 10 { y.near += 1 }
        tallies[label] = y
        if verbose { print("\(row.code) \(label) \(r.engine ?? "-") note \(mine ?? -1) / \(theirs ?? -1) | \(r.name ?? "?") / \(t.name) | \([a.energyKcal, a.sugars, a.saturatedFat, a.salt].map { $0.map(ProductScore.fmt) ?? "-" }) / \([b.energyKcal, b.sugars, b.saturatedFat, b.salt].map { $0.map(ProductScore.fmt) ?? "-" }) | \((r.ingredients ?? "-").prefix(70))") }
    }
}
for (k, y) in tallies.sorted(by: { $0.key > $1.key }) {
    print("\(k) sur \(done): liste \(y.ing), kcal \(y.kcal), sucres \(y.sugars), satures \(y.sat), sel \(y.salt), valeurs FAUSSES \(y.wrong), nom \(y.name), notes \(y.scored), note a 10 points pres \(y.near) ; avec estimation \(y.est), a 15 points pres \(y.estNear)")
}
print("\(String(format: "%.1f", seconds / Double(max(1, done)))) s par produit")
