import Foundation

// MARK: - Medicaments: base officielle francaise
//
// Demande de Theo (27 dec. 2026): "les médocs aussi devraient être notés, dans leur
// composition". La note porte sur les EXCIPIENTS (tout ce qui n'est pas le principe
// actif). Elle ne dit rien du principe actif, de l'efficacite, de la dose ou du danger:
// ces choses ne tiennent pas dans une note sur 100, et l'ecran le dit a chaque fois.
//
// Source: Base de donnees publique des medicaments. Noms, principes actifs et codes-barres
// sont dans l'app (`bdpm_medicines.tsv`, fait par `tools/bdpm/build_index.py`); la liste
// des excipients est lue sur la page officielle du medicament au moment ou on l'ouvre.

/// Ce que la base officielle dit d'un medicament, en plus de ses excipients.
struct MedicineFacts: Codable, Hashable {
    let cis: String
    let form: String
    let routes: [String]
    /// "PARACÉTAMOL 1000 mg": affiche, jamais note.
    let actives: [String]
    let homeopathic: Bool
    /// Sodium par prise, en mg. 0 = "sans sodium" (moins de 23 mg). Nil = pas ecrit.
    var sodiumMg: Double?

    var isOral: Bool { routes.contains { $0.contains("orale") || $0.contains("sublinguale") || $0.contains("buccale") } }
    var isOnSkin: Bool { routes.contains { $0.contains("cutanée") && !$0.contains("sous") } }
    /// Premier mot de la forme: "comprimé", "gélule", "crème".
    var family: String { MedicineIndex.family(form) }
    /// "db:Swissmedic|https://...": registre officiel d'un autre pays, venu du catalogue.
    private var registry: (name: String, page: String)? {
        guard cis.hasPrefix("db:") else { return nil }
        let parts = cis.dropFirst(3).split(separator: "|", maxSplits: 1).map(String.init)
        return (parts.first ?? "registre officiel", parts.count > 1 ? parts[1] : "")
    }
    var pageURL: URL? {
        if let registry { return registry.page.isEmpty ? nil : URL(string: registry.page) }
        if cis.hasPrefix("es:") { return URL(string: "https://cima.aemps.es/cima/publico/lista.html") }
        if cis.hasPrefix("us:") { return URL(string: "https://dailymed.nlm.nih.gov/dailymed/search.cfm?labeltype=all&query=\(cis.dropFirst(3))") }
        return URL(string: "https://base-donnees-publique.medicaments.gouv.fr/medicament/\(cis)/extrait")
    }
    /// Base qui a donne la fiche, citee a l'ecran.
    var database: String {
        if let registry { return registry.name }
        return cis.hasPrefix("es:") ? "CIMA, Agence espagnole des médicaments (AEMPS)" : cis.hasPrefix("us:") ? "openFDA, agence américaine (FDA)"
            : "Base de données publique des médicaments (liste du \(MedicineCatalog.index.date))"
    }
}

struct MedicineIndex {
    struct Record {
        let cis: String
        let name: String
        let form: String
        let routes: [String]
        let holder: String
        let marketed: Bool
        let homeopathic: Bool
        /// Faux: la base officielle ne publie pas la liste d'excipients (autorisation
        /// europeenne, homeopathie). Verifie sur 26 pages: aucune n'a de liste.
        let hasDocument: Bool
        let actives: [String]
        let codes: [String]
        /// Nom sans accents ni majuscules, pour chercher.
        let folded: String

        /// Substances seules, sans la dose.
        var substances: [String] {
            actives.map { a in
                let s = PetLabel.fold(a)
                return s.range(of: #" [0-9]"#, options: .regularExpression).map { String(s[..<$0.lowerBound]) } ?? s
            }.sorted()
        }

        /// Fiche sans ses excipients: `isSummary` la fait completer comme une fiche de recherche.
        func product(barcode: String? = nil) -> CatalogProduct {
            var p = CatalogProduct(barcode: barcode ?? codes.first ?? cis, source: .medicine, name: name)
            p.brand = holder.isEmpty ? nil : holder
            p.countries = ["en:france"]
            p.isSummary = true
            p.medicine = MedicineFacts(cis: cis, form: form, routes: routes, actives: actives, homeopathic: homeopathic)
            return p
        }
    }

    let records: [Record]
    /// Date du fichier de la base ("2026-12-27").
    let date: String
    private let byCode: [String: Int]
    private let byCIS: [String: Int]

    static let shared: MedicineIndex = {
        guard let url = Bundle.main.url(forResource: "bdpm_medicines", withExtension: "tsv"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            AppLog.data.error("Yuko: base des médicaments absente de l'app")
            return MedicineIndex(tsv: "")
        }
        return MedicineIndex(tsv: text)
    }()

    init(tsv: String) {
        var list: [Record] = [], codes: [String: Int] = [:], ids: [String: Int] = [:], day = ""
        for line in tsv.split(separator: "\n") {
            if line.hasPrefix("#") { day = String(line.dropFirst()); continue }
            let c = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard c.count == 8 else { continue }
            let full = c[7].split(separator: " ").map { "34009" + $0 }
            for code in full { codes[code] = list.count }
            ids[c[0]] = list.count
            list.append(Record(cis: c[0], name: c[1], form: c[2], routes: c[3].split(separator: ";").map(String.init), holder: c[4],
                               marketed: c[5].contains("c"), homeopathic: c[5].contains("h"),
                               hasDocument: !c[5].contains("h") && !c[5].contains("e"),
                               actives: c[6].isEmpty ? [] : c[6].components(separatedBy: "; "), codes: full, folded: PetLabel.fold(c[1])))
        }
        records = list; byCode = codes; byCIS = ids; date = day
    }

    func record(barcode: String) -> Record? { byCode[barcode].map { records[$0] } }
    func record(cis: String) -> Record? { byCIS[cis].map { records[$0] } }

    static func family(_ form: String) -> String {
        PetLabel.fold(form).split(whereSeparator: { !$0.isLetter }).first.map(String.init) ?? ""
    }

    /// Medicaments dont le nom COMMENCE par le premier mot tape, ou dont c'est la substance.
    /// Les produits en vente d'abord, puis les noms les plus courts.
    func search(_ query: String, limit: Int, homeopathy: Bool = true) -> [Record] {
        let words = PetLabel.fold(query).split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        guard let first = words.first, first.count >= 4 else { return [] }
        let hits = records.compactMap { r -> (Record, Int)? in
            guard homeopathy || !r.homeopathic else { return nil }
            let brand = r.folded.hasPrefix(first)
            guard brand || r.substances.contains(where: { $0.hasPrefix(first) }) else { return nil }
            guard words.dropFirst().allSatisfy({ ProductScore.hasTerm(r.folded, [$0]) }) else { return nil }
            return (r, (r.marketed ? 0 : 4) + (brand ? 0 : 2) + (r.homeopathic ? 1 : 0))
        }
        return hits.sorted { $0.1 != $1.1 ? $0.1 < $1.1 : $0.0.name.count < $1.0.name.count }.prefix(limit).map(\.0)
    }

    /// Memes substances et meme forme, avec une liste d'excipients publiee.
    func peers(of r: Record, limit: Int) -> [Record] {
        let want = r.substances, family = Self.family(r.form)
        guard !want.isEmpty else { return [] }
        return Array(records.lazy.filter { $0.cis != r.cis && $0.hasDocument && $0.marketed && Self.family($0.form) == family && $0.substances == want }.prefix(limit))
    }
}

// MARK: - Page officielle

enum MedicinePage {
    struct Reading: Equatable {
        /// Nil: la page n'a pas de liste. "Sans objet" = aucun excipient, une vraie reponse.
        var excipients: String?
        var sodiumMg: Double?
    }

    static func parse(_ html: String) -> Reading {
        var list: String?
        // Le resume officiel d'abord (rubrique 6.1), sinon la notice.
        if let a = html.range(of: "id='6.1._Liste_des_excipients'"), let p = html.range(of: "</p>", range: a.upperBound..<html.endIndex) {
            let rest = p.upperBound..<html.endIndex
            let end = html.range(of: "id='6.2", range: rest)?.lowerBound ?? html.range(of: "AmmAnnexeTitre", range: rest)?.lowerBound
            if let end { list = plain(html[p.upperBound..<end]) }
        }
        if (list ?? "").isEmpty, let a = html.range(of: "es autres composants", options: .backwards) {
            let rest = a.upperBound..<html.endIndex
            if let end = html.range(of: #"Qu.est-ce que|AmmAnnexeTitre|AmmNoticeTitre"#, options: .regularExpression, range: rest)?.lowerBound {
                // "Les autres composants (excipients) sont : ..."
                list = plain(html[a.upperBound..<end]).replacingOccurrences(of: #"^[^:\n]{0,80}\b(sont|est)\b\s*:?\s*"#, with: "", options: .regularExpression)
            }
        }
        if let l = list, l.filter(\.isLetter).count < 3 || l.count > 6000 { list = nil }
        return Reading(excipients: list, sodiumMg: sodium(plain(html[...])))
    }

    /// Texte sans balises. Quelques pages sont encodees deux fois ("protÃ©ines").
    static func plain(_ html: Substring) -> String {
        var s = html.replacingOccurrences(of: #"<[^>]*$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)</(?:p|li|td|th|tr|h[1-6]|div|dt|dd)>|<br[^>]*>"#, with: "\n", options: .regularExpression)
            .replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        for (code, char) in [("&nbsp;", " "), ("&#160;", " "), ("&#8217;", "’"), ("&rsquo;", "’"), ("&#39;", "'"), ("&#039;", "'"), ("&quot;", "\""),
                             ("&eacute;", "é"), ("&egrave;", "è"), ("&ecirc;", "ê"), ("&agrave;", "à"), ("&ocirc;", "ô"), ("&icirc;", "î"),
                             ("&ccedil;", "ç"), ("&oelig;", "œ"), ("&lt;", "<"), ("&gt;", ">"), ("&amp;", "&")] {
            s = s.replacingOccurrences(of: code, with: char)
        }
        // "&#193;" (CIMA) ou "&#xa0;": n'importe quel caractere par son numero.
        s = s.replacing(#/&#(x?)([0-9A-Fa-f]{1,6});/#) { m in
            UInt32(m.2, radix: m.1.isEmpty ? 10 : 16).flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? " "
        }
        if s.contains("Ã©") || s.contains("Ã¨"), let d = s.data(using: .windowsCP1252, allowLossyConversion: true) {
            s = String(decoding: d, as: UTF8.self).replacingOccurrences(of: "\u{FFFD}", with: "")
        }
        return s.replacingOccurrences(of: #"[ \t\u{A0}]+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s*\n\s*"#, with: "\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Phrase obligatoire en Europe: "contient 394 mg de sodium par comprimé" ou "moins de
    /// 1 mmol (23 mg)". "300 mg de benzoate de sodium" n'est pas du sodium.
    static func sodium(_ text: String) -> Double? {
        let t = PetLabel.fold(text)
        let doses = t.matches(of: #/([0-9][0-9 ]*(?:[.,][0-9]+)?) ?mg (?:\([^)]*\) )?de sodium\b/#).compactMap { m -> Double? in
            // Le seuil de 23 mg est cite partout: seule une vraie teneur compte.
            let before = t[..<m.range.lowerBound].suffix(40)
            guard !before.contains("mmol"), !before.contains("moins de") else { return nil }
            return Double(m.1.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: ",", with: "."))
        }.filter { $0 <= 5000 }
        if let most = doses.max() { return most }
        return t.contains("sans sodium") || t.range(of: #"moins de 1 ?mmol"#, options: .regularExpression) != nil ? 0 : nil
    }
}

// MARK: - Reseau

enum MedicineCatalog {
    /// Remplacable dans les tests.
    nonisolated(unsafe) static var index: MedicineIndex = .shared

    /// La fiche officielle derriere un code-barres ou une fiche d'une autre base.
    static func record(for p: CatalogProduct) -> MedicineIndex.Record? {
        p.medicine.flatMap { index.record(cis: $0.cis) } ?? index.record(barcode: p.barcode)
    }

    /// La fiche avec ses excipients. Le statut 0 = reseau, a reessayer.
    static func load(_ r: MedicineIndex.Record, barcode: String? = nil) async -> (ProductCatalog.Lookup, Int) {
        var p = r.product(barcode: barcode)
        p.isSummary = nil
        // Ces fiches n'ont pas de liste publiee: rien a demander au serveur.
        guard r.hasDocument, let url = p.medicine?.pageURL else { return (.found(p), 200) }
        do {
            let (data, response) = try await ProductCatalog.session.data(for: URLRequest(url: url, timeoutInterval: 20))
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            // 404: medicament retire depuis. La fiche reste, sans excipients.
            guard status == 200 || status == 404 else { return (.unavailable("La base des médicaments ne répond pas (erreur \(status))."), status) }
            if status == 200 {
                let page = MedicinePage.parse(String(decoding: data, as: UTF8.self))
                if let text = page.excipients { p.setPhotographedIngredients(text) }
                p.medicine?.sodiumMg = page.sodiumMg
            }
            return (.found(p), status)
        } catch {
            return (.unavailable("La base des médicaments ne répond pas. Vérifie ta connexion."), 0)
        }
    }

    /// Pas de liste d'excipients: mediane de medicaments de meme substance et de meme forme,
    /// sinon de la meme forme.
    /// Debut du nom de la premiere substance, commun au latin, a l'anglais et au francais.
    static func substanceStem(_ p: CatalogProduct) -> String? {
        guard let word = p.medicine?.actives.first.map(PetLabel.fold)?.split(whereSeparator: { !$0.isLetter }).first.map(String.init), word.count >= 6 else { return nil }
        for end in ["inum", "umum", "um", "e", "a", "o"] where word.hasSuffix(end) && word.count - end.count >= 6 { return String(word.dropLast(end.count)) + (end == "inum" ? "in" : "") }
        return word
    }

    static func estimate(_ p: CatalogProduct, key: String) async -> ProductCompletion.EstimateOutcome {
        let own = record(for: p) ?? index.search(nameWords(p), limit: 1, homeopathy: false).first
            // Nom inconnu en France: la meme substance ("Pravastatin", "Amoxicillinum") y existe souvent.
            ?? substanceStem(p).flatMap { index.search($0, limit: 1, homeopathy: false).first }
        if let own, !own.homeopathic {
            // Fiche etrangere reconnue par son nom: le produit francais compte aussi.
            let same = (record(for: p) == nil && own.hasDocument ? [own] : []) + index.peers(of: own, limit: 6)
            if same.count >= ProductEstimate.minimum {
                let values = await withTaskGroup(of: (Int?, Bool).self) { group in
                    for r in same {
                        group.addTask {
                            if let known = await PeerScores.shared.values[r.cis] { return (known, true) }
                            let (l, _) = await load(r)
                            guard case .found(let f) = l else { return (nil, false) }
                            let v = f.ingredientsText == nil ? nil : ProductScore.evaluate(f).value
                            await PeerScores.shared.save(v, r.cis)
                            return (v, true)
                        }
                    }
                    return await group.reduce(into: [(Int?, Bool)]()) { $0.append($1) }
                }
                let rated = values.compactMap(\.0).map(Double.init)
                if rated.count >= ProductEstimate.minimum, let m = ProductEstimate.median(rated) {
                    let what = own.substances.joined(separator: " + ") + ", " + own.form
                    return .made(.init(key: key, value: Int(m.rounded()), count: rated.count, basis: what, nutriments: .init(), madeAt: Date()))
                }
                if values.contains(where: { !$0.1 }) { return .unavailable }
            }
        }
        let family = own.map { MedicineIndex.family($0.form) } ?? ""
        let m = formMedians[family] ?? formMedians[""]!
        return .made(.init(key: key, value: m.value, count: m.count, basis: m.label, nutriments: .init(), madeAt: Date()))
    }

    /// Notes deja calculees: cinq boites de Doliprane se comparent aux memes medicaments.
    private actor PeerScores {
        static let shared = PeerScores()
        private(set) var values: [String: Int?] = [:]
        func save(_ v: Int?, _ cis: String) { values.updateValue(v, forKey: cis) }
    }

    /// Premier mot du nom qui n'est pas une forme ou une dose ("Comprimés Doliprane 500").
    private static func nameWords(_ p: CatalogProduct) -> String {
        let skip: Set<String> = ["comprime", "comprimes", "gelule", "gelules", "sirop", "boite", "medicament"]
        return PetLabel.fold(p.name).split(whereSeparator: { !$0.isLetter }).map(String.init).first { $0.count >= 4 && !skip.contains($0) } ?? ""
    }

    /// Notes medianes mesurees le 27 dec. 2026 sur 407 medicaments vendus, tires a intervalle
    /// regulier dans la base (`tools/yuko-bench/search.sh --medicines 400`). A remesurer si la
    /// methode change. Moins de 5 medicaments d'une forme: la mediane de toutes les formes.
    static let formMedians: [String: (value: Int, count: Int, label: String)] = [
        "": (85, 407, "médicaments, toutes formes"),
        "comprime": (75, 197, "comprimés"), "solution": (100, 60, "solutions"), "gelule": (70, 46, "gélules"),
        "poudre": (100, 29, "poudres"), "suspension": (95, 13, "suspensions"), "collyre": (95, 8, "collyres"),
        "granules": (67, 7, "granulés"), "gel": (95, 7, "gels"), "capsule": (75, 7, "capsules"), "pommade": (100, 5, "pommades"),
    ]
}
