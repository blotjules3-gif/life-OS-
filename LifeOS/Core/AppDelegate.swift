import UIKit
import UserNotifications

// MARK: - AppDelegate

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        // Avant toute ecriture de fichier: sur un Mac sans sandbox, sortir les
        // fichiers de LifeOS du vrai ~/Documents vers son dossier prive.
        AppPaths.migrateIfNeeded()

        // Enregistrement précoce des polices personnalisées (Satoshi)
        _ = AppFont.sans(size: 14)

        // Override langue AVANT toute UI — l'user peut avoir forcé FR ou EN
        // depuis les réglages. Sans ce call précoce, iOS resterait sur la langue
        // système jusqu'au prochain relaunch.
        LanguageForcer.applyPersistedChoice()

        // Observabilité — no-op tant que le SDK Sentry n'est pas ajouté au projet.
        // Voir docs/observability/SENTRY_SETUP.md pour l'activation.
        SentryConfig.start()

        UNUserNotificationCenter.current().delegate = NotificationDelegate.shared

        // Enregistrement APNs — nécessaire pour les push distantes depuis le backend.
        // Le token est capturé dans didRegisterForRemoteNotificationsWithDeviceToken.
        application.registerForRemoteNotifications()

        // Fond système immédiat sur toutes les fenêtres — évite le flash blanc en mode sombre.
        DispatchQueue.main.async {
            for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
                scene.windows.forEach { $0.backgroundColor = UIColor.systemBackground }
                #if targetEnvironment(macCatalyst)
                scene.sizeRestrictions?.minimumSize = CGSize(width: 360, height: 580)
                scene.titlebar?.titleVisibility = .visible
                #endif
            }
        }

        // Catégorie alarme — action "Ouvrir" pour amener l'app en foreground immédiatement
        let openAction = UNNotificationAction(
            identifier: "OPEN_ALARM",
            title: "Ouvrir Re:solve",
            options: [.foreground]
        )
        let alarmCategory = UNNotificationCategory(
            identifier: "LIFEOS_ALARM",
            actions: [openAction],
            intentIdentifiers: [],
            options: [.customDismissAction]
        )

        // Catégorie CONFIRMATION — « Tu as bien fait X ? » avec 2 boutons.
        let yes = UNNotificationAction(identifier: "CONFIRM_YES", title: "Oui", options: [])
        let no  = UNNotificationAction(identifier: "CONFIRM_NO",  title: "Pas encore", options: [])
        let confirmCategory = UNNotificationCategory(
            identifier: "LIFEOS_CONFIRM",
            actions: [yes, no],
            intentIdentifiers: [],
            options: []
        )

        // Catégorie HABIT — rappel d'habitude avec 3 actions inline :
        // marquer faite, snooze 30 min, ouvrir l'app.
        let habitDone = UNNotificationAction(identifier: "HABIT_DONE", title: "Marquer fait", options: [])
        let habitSnooze = UNNotificationAction(identifier: "HABIT_SNOOZE", title: "Dans 30 min", options: [])
        let habitCategory = UNNotificationCategory(
            identifier: "LIFEOS_HABIT",
            actions: [habitDone, habitSnooze],
            intentIdentifiers: [],
            options: []
        )

        // Catégorie COACH — message proactif du coach avec 1 bouton "Ouvrir".
        let coachOpen = UNNotificationAction(identifier: "COACH_OPEN", title: "Répondre", options: [.foreground])
        let coachCategory = UNNotificationCategory(
            identifier: "LIFEOS_COACH",
            actions: [coachOpen],
            intentIdentifiers: [],
            options: []
        )

        UNUserNotificationCenter.current().setNotificationCategories([
            alarmCategory, confirmCategory, habitCategory, coachCategory
        ])

        // Coach proactif : enregistre le BGTask (obligatoire au premier launch,
        // sinon iOS refusera de le déclencher). Schedule le premier refresh
        // dans 12h — iOS décide de l'heure exacte selon usage.
        // Prérequis Info.plist : BGTaskSchedulerPermittedIdentifiers doit
        // contenir "com.blotjules.lifeos.coach.proactive".
        CoachProactiveScheduler.registerBackgroundTask()
        CoachProactiveScheduler.scheduleNextRefresh()

        return true
    }
}

// MARK: - Délégué notifications (alarme)

final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationDelegate()
    private override init() { super.init() }

    private let alarmIds: Set<String> = ["lifeos.wakeup", "lifeos.wakeup.snooze"]
    /// Réveil sur certains jours seulement : un déclencheur par jour (`lifeos.wakeup.dayN`).
    /// Les annonces « dans 5 minutes » ont un autre préfixe et ne lancent pas la sonnerie.
    private func isAlarm(_ id: String) -> Bool {
        alarmIds.contains(id) || id.hasPrefix(NotificationManager.alarmDayPrefix)
    }

    // App en FOREGROUND — notification arrive
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        let id = notification.request.identifier

        if isAlarm(id) {
            await MainActor.run { AlarmManager.shared.triggerAlarm() }
            // Laisser le son système jouer aussi : assure que l'alarme sonne
            // même si l'app est en foreground sur un autre écran
            return [.sound]
        }

        if id == "lifeos.wakeup.preview" {
            // App en foreground — démarre le widget si pas déjà actif
            if #available(iOS 16.1, *) {
                let info = notification.request.content.userInfo
                let h = info["alarmHour"] as? Int ?? 7
                let m = info["alarmMinute"] as? Int ?? 0
                let timeString = String(format: "%02d:%02d", h, m)
                await AlarmLiveActivityManager.shared.startScheduled(alarmTimeString: timeString)
            }
            return [] // pas de bannière — le widget suffit
        }

        return [.banner, .sound, .list]
    }

    // App en BACKGROUND ou fermée — utilisateur tape la notification
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let id = response.notification.request.identifier
        if isAlarm(id) {
            await MainActor.run { AlarmManager.shared.triggerAlarm() }
        }
        if id == "lifeos.weekly_bilan" {
            await MainActor.run {
                NotificationCenter.default.post(name: .lifeOSOpenWeeklyBilan, object: nil)
            }
        }

        // F01 audit forensique — tap sur notif SmartReminder personnalisée.
        // Identifier pattern : "custom.<stableID>.<weekday>.<hour>.<minute>"
        // ou "custom.<stableID>.confirm". On extrait le title/body pour
        // pré-remplir le chat coach avec un contexte utile.
        if id.hasPrefix("custom.") {
            let title = response.notification.request.content.title
            let body = response.notification.request.content.body
            let prefill: String
            if id.hasSuffix(".confirm") {
                prefill = "Tu me demandais de vérifier : \(title). Fait ou pas encore ?"
            } else {
                prefill = "Rappel : \(title). \(body). J'en fais quoi ?"
            }
            // Par le routeur : a froid, l'interface n'est pas encore montee et un
            // avis NotificationCenter serait perdu. Le routeur le garde en file.
            await MainActor.run { DeepLinkRouter.shared.send(.coach(prefill: prefill)) }
        }

        // Réponse à une notif de CONFIRMATION (compléments, salle, etc.)
        let content = response.notification.request.content

        // Rappel de cours Trilingo : ouvre la leçon elle-même, pas seulement l'accueil
        // (audit du 1er oct. : le toucher n'ouvrait rien).
        // `route` accepte un nom d'outil connu ("trilingo") ou un lien complet
        // ("lifeos://water"). Passe par la file du routeur : rien n'est perdu a froid.
        if let route = content.userInfo["route"] as? String, let link = ToolRoute.link(for: route) {
            await MainActor.run { DeepLinkRouter.shared.send(link) }
        }
        if content.categoryIdentifier == "LIFEOS_CONFIRM" {
            let info = content.userInfo
            let key = info["confirmKey"] as? String ?? id
            let label = info["confirmLabel"] as? String ?? "ça"
            let action = response.actionIdentifier
            if action == "CONFIRM_YES" || action == UNNotificationDefaultActionIdentifier {
                ConfirmationStore.shared.markDone(key)
                // Complement : la prise compte aussi dans l'historique et le stock.
                if action == "CONFIRM_YES" {
                    await MainActor.run {
                        if let ctx = SharedModelContextProvider.shared.context {
                            SupplementDoseLog.logTaken(confirmKey: key, in: ctx)
                        }
                    }
                }
            } else if action == "CONFIRM_NO" {
                // Petit rappel dans 30 min.
                NotificationManager.shared.scheduleAfter(
                    id: "\(key).snooze",
                    title: "Petit rappel",
                    body: "\(label) — quand tu peux.",
                    seconds: 30 * 60
                )
            }
        }

        // Réponse à une notif HABIT (marquer fait / snooze).
        if content.categoryIdentifier == "LIFEOS_HABIT" {
            let info = content.userInfo
            let habitName = info["habitName"] as? String ?? ""
            let action = response.actionIdentifier
            if action == "HABIT_DONE" {
                // Ordre explicite "cocher", par identifiant stable: rejoue au prochain
                // premier plan (HabitSync), sans effet s'il est deja coche.
                if let habitID = info["habitID"] as? String, !habitID.isEmpty {
                    do { try HabitOps.enqueue(HabitOp(habitID: habitID, action: .complete, source: "notification")) }
                    catch { AppLog.general.error("habitude non enregistrée depuis la notification: \(error.localizedDescription, privacy: .public)") }
                }
            } else if action == "HABIT_SNOOZE" {
                NotificationManager.shared.scheduleAfter(
                    id: "\(id).snooze",
                    title: "Rappel habitude",
                    body: "\(habitName) — tu peux le faire.",
                    seconds: 30 * 60
                )
            }
        }

        // Réponse à une notif COACH (proactif) — foreground automatique via action.
        // Le CoachProactiveScheduler passe un prefill via userInfo["lifeos.deeplink"]
        // au format lifeos://coach?prefill=<encoded>. On extrait le message pour
        // le préremplir dans le chat au moment de l'ouverture.
        if content.categoryIdentifier == "LIFEOS_COACH" || content.threadIdentifier == "coach.proactive",
           response.actionIdentifier == "COACH_OPEN"
             || response.actionIdentifier == UNNotificationDefaultActionIdentifier {
            let info = content.userInfo
            let signal = info["lifeos.signal"] as? String
            let prefill = await MainActor.run { self.extractCoachPrefill(from: info) }
            await MainActor.run {
                if let signal { AnalyticsEvents.coachProactiveOpened(signal: signal) }
                DeepLinkRouter.shared.send(.coach(prefill: prefill))
            }
        }
    }

    /// Extrait le paramètre `prefill` d'un userInfo notif proactif. Accepte
    /// soit `lifeos.deeplink` (URL encodée) soit `prefill` direct.
    ///
    /// Loop 20 — token spécial `[MONTHLY_REVIEW]` : remplace par le résumé
    /// texte généré au moment du tap (données à jour, pas figées à la
    /// programmation de la notif).
    @MainActor
    private func extractCoachPrefill(from userInfo: [AnyHashable: Any]) -> String? {
        let raw: String?
        if let direct = userInfo["prefill"] as? String, !direct.isEmpty {
            raw = direct
        } else if let deeplink = userInfo["lifeos.deeplink"] as? String,
                  let url = URL(string: deeplink),
                  let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
                  let prefillItem = components.queryItems?.first(where: { $0.name == "prefill" }),
                  let value = prefillItem.value?.removingPercentEncoding,
                  !value.isEmpty {
            raw = value
        } else {
            raw = nil
        }
        guard let raw else { return nil }
        // Token [MONTHLY_REVIEW] → génère le vrai résumé à la volée
        if raw.contains("[MONTHLY_REVIEW]") {
            let review = MonthlyReviewGenerator.generateSummary()
            return raw.replacingOccurrences(of: "[MONTHLY_REVIEW]", with: review)
        }
        return raw
    }
}

// MARK: - APNs Token

extension AppDelegate {
    func application(_ application: UIApplication,
                     didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        let token = deviceToken.map { String(format: "%02x", $0) }.joined()
        UserDefaults.standard.set(token, forKey: "apnsToken")
    }

    func application(_ application: UIApplication,
                     didFailToRegisterForRemoteNotificationsWithError error: Error) {
        AppLog.notif.error("APNs registration failed: \(error.localizedDescription, privacy: .public)")
    }
}

extension Notification.Name {
    static let lifeOSOpenAIChat      = Notification.Name("lifeOSOpenAIChat")
    static let lifeOSOpenWeeklyBilan = Notification.Name("lifeOSOpenWeeklyBilan")
    static let lifeOSOpenModule      = Notification.Name("lifeOSOpenModule")
    static let lifeOSOpenFoodScan    = Notification.Name("lifeOSOpenFoodScan")
}


/// Routes portées par les notifications (`userInfo["route"]`) vers un outil précis.
enum ToolRoute {
    struct Target: Equatable { let category: AppCategory; let tool: String }
    static func target(for route: String) -> Target? {
        switch route {
        case "trilingo": return Target(category: .learning, tool: "Trilingo")
        case "streakz": return Target(category: .fitness, tool: "Streakz")
        case "breathwerk": return Target(category: .mind, tool: "Breathwerk")
        case "headplace": return Target(category: .mind, tool: "Headplace")
        case "endlo": return Target(category: .mind, tool: "Endlo")
        case "daylia": return Target(category: .mind, tool: "Daylia")
        case "fabuleux": return Target(category: .mind, tool: "Fabuleux")
        default: return nil
        }
    }
    /// L'outil d'une catégorie par son nom écrit dans le code (stable, contrairement au titre affiché).
    static func tool(_ name: String, in category: AppCategory) -> CategoryTool? {
        category.tools.first { $0.defaultTitle == name }
    }

    /// Lien a ouvrir pour une route de notification : nom d'outil connu, ou URL `lifeos://`.
    static func link(for route: String) -> DeepLink? {
        if let t = target(for: route) { return .tool(t.category, t.tool) }
        if let url = URL(string: route) { return DeepLink(url: url) }
        return nil
    }
}
