import Foundation

/// Noms affiches des outils, pilotes depuis la table Notion.
///
/// Theo renomme un outil dans Notion, le serveur `lifeos-names` relit la
/// table, et l'app recupere les noms a chaque ouverture: pas besoin d'une
/// nouvelle version sur TestFlight pour changer un nom.
///
/// La cle Notion n'est PAS dans l'app. Elle vit sur le serveur, parce qu'une
/// cle embarquee dans un binaire iOS se lit en deux minutes.
///
/// L'app ne depend jamais du reseau pour afficher un nom: hors ligne, elle
/// garde les derniers noms recus, et sans eux, les noms ecrits dans le code.
enum ToolNames {

    /// Cle de stockage. Les vues l'observent via @AppStorage pour se
    /// redessiner quand de nouveaux noms arrivent.
    /// v2: la v1 gardait des noms proches d'apps connues, refuses par Apple (regle 4.3, oct. 2026).
    static let storageKey = "toolNames.v2"
    static let endpoint = URL(string: "https://lifeos-names.chifandcopt.workers.dev/names")!
    static let maxLength = 40

    /// Noms affiches quand l'alias est trop long ou en anglais. Les autres outils affichent leur
    /// alias. Le nom ecrit dans CategoryHub (`defaultTitle`) reste l'identifiant des liens et des
    /// reglages: il ne s'affiche nulle part.
    static let plain: [String: String] = [
        "Heure de coucher optimale": "Heure de coucher",
        "Power nap": "Sieste",
        "Symptômes": "Symptômes du cycle",
        "Historique": "Historique du cycle",
        "Score de récupération": "Récupération",
        "Scan code-barres santé": "Scan produits",
        "Calories par photo": "Calories en photo",
        "Streaks & habitudes": "Séries d'habitudes",
        "Garde-robe & outfits": "Garde-robe",
        "Respiration & cohérence": "Respiration",
        "To-do intelligente": "Tâches",
        "Time-blocking auto": "Planning du jour",
        "Habit tracker": "Habitudes",
        "Notes & second cerveau": "Notes",
        "Split entre potes": "Dépenses partagées",
        "Net worth & FIRE": "Patrimoine & FIRE",
        "Simulateur fiscalité": "Simulateur d'impôts",
        "Suivi des candidatures": "Candidatures",
        "Mock interview": "Entretien blanc",
        "Micro-learning du jour": "Notions du jour",
        "Plan de montée en compétence": "Plan de progression",
        "Anti-gaspi & péremption": "Dates de péremption",
        "Recettes avec les restes": "Recettes des restes",
        "Maintenance récurrente": "Entretien maison",
        "CRM personnel": "Mes contacts",
        "Anniversaires & cadeaux": "Anniversaires",
        "Sorties & events": "Sorties",
        "Générateur de courriers": "Courriers types",
    ]

    static func display(alias: String, code: String) -> String {
        name(for: alias) ?? plain[alias] ?? (alias.isEmpty ? code : alias)
    }

    /// Lit la reponse du serveur. Pure, donc testable sans reseau.
    ///
    /// Un nom vide ou demesure est ecarte ligne par ligne: une faute de
    /// frappe dans Notion ne doit pas vider un bouton ni casser une grille.
    static func parse(_ data: Data) -> [String: String]? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let raw = obj["names"] as? [String: Any]
        else { return nil }
        var out: [String: String] = [:]
        for (alias, value) in raw {
            guard let s = value as? String else { continue }
            let name = s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard !name.isEmpty, name.count <= maxLength else { continue }
            out[alias] = name
        }
        return out.isEmpty ? nil : out
    }

    /// Petit cache: `name(for:)` est appele pour chaque outil a chaque rendu,
    /// et relire le JSON 83 fois par ecran serait du gachis. Verrouille parce
    /// qu'il peut etre lu depuis plusieurs fils.
    private final class Cache: @unchecked Sendable {
        let lock = NSLock()
        var raw: String?
        var names: [String: String] = [:]
    }
    private static let cache = Cache()

    static func current(_ defaults: UserDefaults = .standard) -> [String: String] {
        let raw = defaults.string(forKey: storageKey) ?? ""
        cache.lock.lock(); defer { cache.lock.unlock() }
        if raw == cache.raw { return cache.names }
        let names = raw.data(using: .utf8).flatMap(parse) ?? [:]
        cache.raw = raw
        cache.names = names
        return names
    }

    /// Nom a afficher pour un outil, ou nil pour garder celui du code.
    static func name(for alias: String) -> String? {
        alias.isEmpty ? nil : current()[alias]
    }

    /// Recupere les noms. Silencieux en cas d'echec: les noms deja connus
    /// restent en place, rien ne s'affiche de travers.
    ///
    /// Sur le fil principal: l'ecriture reveille les vues qui observent la
    /// cle, et l'attente reseau ne bloque pas l'interface pour autant.
    @MainActor
    static func refresh(_ defaults: UserDefaults = .standard) async {
        var req = URLRequest(url: endpoint)
        req.timeoutInterval = 8
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let names = parse(data),
              let stored = try? JSONSerialization.data(withJSONObject: ["names": names], options: [.sortedKeys]),
              let text = String(data: stored, encoding: .utf8)
        else {
            AppLog.general.info("noms des outils: pas de mise a jour, on garde les derniers connus")
            return
        }
        if defaults.string(forKey: storageKey) != text {
            defaults.set(text, forKey: storageKey)
        }
    }
}
