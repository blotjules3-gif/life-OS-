import SwiftUI

// MARK: - Objectif principal

enum OnboardingGoal: String, CaseIterable, Identifiable {
    case health, performance, money, mind, habits
    var id: String { rawValue }

    var label: String {
        switch self {
        case .health:      return "Santé & forme"
        case .performance: return "Performance"
        case .money:       return "Argent & carrière"
        case .mind:        return "Focus & bien-être"
        case .habits:      return "Meilleures habitudes"
        }
    }

    var icon: String {
        switch self {
        case .health:      return "heart.fill"
        case .performance: return "bolt.fill"
        case .money:       return "chart.line.uptrend.xyaxis"
        case .mind:        return "brain.head.profile"
        case .habits:      return "checkmark.seal.fill"
        }
    }

    var color: Color {
        switch self {
        case .health:      return Theme.fitness
        case .performance: return Theme.energy
        case .money:       return Theme.finance
        case .mind:        return Theme.mind
        case .habits:      return Theme.productivity
        }
    }

    var modules: [AppCategory] {
        switch self {
        case .health:      return [.fitness, .nutrition, .sleep, .looks]
        case .performance: return [.fitness, .productivity, .learning, .mind]
        case .money:       return [.finance, .invest, .career, .admin]
        case .mind:        return [.mind, .productivity, .sleep, .social]
        case .habits:      return [.productivity, .fitness, .sleep, .nutrition]
        }
    }
}

// MARK: - Conteneur onboarding

struct OnboardingView: View {
    @AppStorage(AppStorageKeys.userName) private var savedName = ""
    @AppStorage(AppStorageKeys.userGender) private var savedGender = ""
    @AppStorage(AppStorageKeys.onboardingDone) private var onboardingDone = false
    @AppStorage(AppStorageKeys.isAuthenticated) private var isAuthenticated = false

    @State private var showAuthModal = false

    @AppStorage(AppStorageKeys.homeShortcuts) private var homeShortcuts = "tabata,calories,scan,todo,fasting,water,habits,mood"
    @AppStorage(AppStorageKeys.recommendedModules) private var recommendedModulesRaw = ""
    @AppStorage(AppStorageKeys.onboardingGoalsRaw) private var onboardingGoalsRaw = ""
    @AppStorage(AppStorageKeys.wakeupHour) private var savedWakeupHour = 7
    @AppStorage(AppStorageKeys.wakeupMinute) private var savedWakeupMinute = 0
    @AppStorage(AppStorageKeys.wakeupEnabled) private var savedWakeupEnabled = false
    @AppStorage(AppStorageKeys.habitModulesRaw) private var habitModulesRaw = ""

    @AppStorage(AppStorageKeys.lifeProfile) private var savedLifeProfile = ""
    @AppStorage(AppStorageKeys.userHasCycle) private var savedHasCycle = false
    @AppStorage(AppStorageKeys.userHormonalContext) private var savedHormonalContext = ""
    @Environment(\.modelContext) private var ctx
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var step = 0
    @State private var goingBack = false
    @State private var showQuickStart = false
    @State private var name = ""
    @State private var gender = ""
    @State private var hasCycle = false
    @State private var hormonalContext = ""
    @State private var lifeProfile: LifeProfile?
    @State private var goals: Set<OnboardingGoal> = []
    @State private var interests: Set<AppCategory> = []
    /// Lot 8 : jusqu'a 3 domaines prioritaires, choisis parmi les interets.
    @State private var priorities: [AppCategory] = []
    @State private var wakeHour = 7
    @State private var wakeMinute = 0
    @State private var showNotifPrePrompt = false

    private var recommendations: [AppCategory] {
        var seen = Set<AppCategory>()
        var result: [AppCategory] = []
        let profileModules = lifeProfile?.priorityModules ?? []
        let goalModules = OnboardingGoal.allCases
            .filter { goals.contains($0) }
            .flatMap { $0.modules }
        // Intérêts explicites EN PREMIER, puis profil de vie, puis objectifs
        for cat in Array(interests) + profileModules + goalModules {
            if seen.insert(cat).inserted { result.append(cat) }
        }
        var recs = Array(result.prefix(8))
        if gender == "femme" || gender == "autre" {
            recs.removeAll { $0 == .cycle }
            recs = Array(recs.prefix(7))
            recs.insert(.cycle, at: 0)
        }
        return recs
    }

    private var stepTransition: AnyTransition {
        if reduceMotion { return .opacity }
        return .asymmetric(
            insertion: .move(edge: goingBack ? .leading : .trailing)
                .combined(with: .opacity)
                .animation(.spring(response: 0.38, dampingFraction: 0.88).delay(0.08)),
            removal: .move(edge: goingBack ? .trailing : .leading)
                .combined(with: .opacity)
                .animation(.spring(response: 0.28, dampingFraction: 0.9))
        )
    }

    private func advance(to next: Int) {
        goingBack = false
        let anim: Animation? = reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.9)
        withAnimation(anim) { step = next }
    }

    private func goBack() {
        goingBack = true
        let anim: Animation? = reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.9)
        withAnimation(anim) { step -= 1 }
    }

    private func buildShortcuts(from cats: [AppCategory]) -> String {
        let mapping: [AppCategory: [ShortcutTool]] = [
            .fitness:      [.tabata, .habits],
            .nutrition:    [.calories, .fasting, .water, .scan],
            .sleep:        [.bedtime, .nap],
            .looks:        [.progressPhotos],
            .mind:         [.focus, .mood, .breathing],
            .productivity: [.todo, .focus],
            .finance:      [.budget],
            .invest:       [.portfolio],
            .learning:     [.flashcards],
        ]
        var seen = Set<ShortcutTool>()
        var tools: [ShortcutTool] = []
        for cat in cats {
            for tool in (mapping[cat] ?? []) where seen.insert(tool).inserted {
                tools.append(tool)
            }
        }
        return tools.prefix(8).map { $0.rawValue }.joined(separator: ",")
    }

    private func applyGenderDefaults(gender: String) {
        switch gender {
        case "femme":
            UserDefaults.standard.set(1800, forKey: "kcalGoal")
            UserDefaults.standard.set(110,  forKey: "proteinGoal")
            UserDefaults.standard.set(2000, forKey: "waterGoal")
        case "homme":
            UserDefaults.standard.set(2200, forKey: "kcalGoal")
            UserDefaults.standard.set(150,  forKey: "proteinGoal")
            UserDefaults.standard.set(2500, forKey: "waterGoal")
        default:
            UserDefaults.standard.set(2000, forKey: "kcalGoal")
            UserDefaults.standard.set(130,  forKey: "proteinGoal")
            UserDefaults.standard.set(2200, forKey: "waterGoal")
        }
    }

    private func createPendingHabits() {
        let modules = habitModulesRaw.split(separator: ",").map(String.init)
        HabitDefaults.insertPendingHabits(for: modules, into: ctx)
    }

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()

            VStack(spacing: 0) {
                // Barre de progression (steps 1–7)
                if step >= 1 && step <= 7 {
                    HStack(spacing: 6) {
                        ForEach(1...7, id: \.self) { s in
                            Capsule()
                                .fill(step >= s ? Color.accentColor : Color.primary.opacity(0.1))
                                .frame(height: 4)
                        }
                    }
                    .padding(.horizontal, Theme.padWide)
                    .padding(.top, 56)
                    .padding(.bottom, 16)
                    .animation(.spring(duration: 0.35), value: step)
                }

                // Bouton retour (steps 2–7)
                if step >= 2 && step <= 7 {
                    HStack {
                        Button {
                            goBack()
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(10)
                        }
                        .buttonStyle(.plain)
                        Spacer()
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 4)
                }

                // Étape active
                ZStack {
                    switch step {
                    case 0:
                        OnboardingWelcome(
                            onNext: { advance(to: 1) },
                            onQuickStart: { showQuickStart = true },
                            onSignIn: {
                                isAuthenticated = false
                                showAuthModal = true
                            }
                        )
                        .transition(stepTransition)
                    case 1:
                        OnboardingName(name: $name, gender: $gender) {
                            savedName = name.trimmingCharacters(in: .whitespaces)
                            savedGender = gender
                            advance(to: (gender == "femme" || gender == "autre") ? 2 : 3)
                        }
                        .transition(stepTransition)
                    case 2:
                        OnboardingHormonalContext(hasCycle: $hasCycle, hormonalContext: $hormonalContext) {
                            savedHasCycle = hasCycle
                            savedHormonalContext = hormonalContext
                            advance(to: 3)
                        }
                        .transition(stepTransition)
                    case 3:
                        OnboardingLifeProfile(selected: $lifeProfile) {
                            savedLifeProfile = lifeProfile?.rawValue ?? ""
                            if let p = lifeProfile { UserDefaults.standard.set(p.sportHour, forKey: "sportHour") }
                            advance(to: 4)
                        }
                        .transition(stepTransition)
                    case 4:
                        OnboardingGoalStep(selected: $goals) { advance(to: 5) }
                            .transition(stepTransition)
                    case 5:
                        OnboardingInterests(selected: $interests, priorities: $priorities) { advance(to: 6) }
                            .transition(stepTransition)
                    case 6:
                        OnboardingModuleSetup(modules: Array(interests)) { moduleAnswers in
                            for (module, config) in moduleAnswers {
                                if let data = try? JSONSerialization.data(withJSONObject: config),
                                   let str = String(data: data, encoding: .utf8) {
                                    UserDefaults.standard.set(str, forKey: "moduleConfig_\(module)")
                                }
                            }
                            advance(to: 7)
                        }
                        .transition(stepTransition)
                    case 7:
                        OnboardingWakeTime(hour: $wakeHour, minute: $wakeMinute) {
                            savedWakeupHour = wakeHour
                            savedWakeupMinute = wakeMinute
                            savedWakeupEnabled = true
                            advance(to: 8)
                        }
                        .transition(stepTransition)
                    case 8:
                        OnboardingResults(
                            name: savedName,
                            recommendations: recommendations,
                            onDone: { finalModules in
                                recommendedModulesRaw = finalModules.map { $0.rawValue }.joined(separator: ",")
                                // Domaines prioritaires : le choix explicite, sinon les 3 premiers
                                // modules retenus (jamais une liste vide par oubli).
                                PriorityDomains.save(priorities.isEmpty
                                                     ? PriorityDomains.seed(recommendedRaw: recommendedModulesRaw)
                                                     : priorities)
                                onboardingGoalsRaw = Array(goals).map { $0.rawValue }.joined(separator: ",")
                                if !finalModules.isEmpty { homeShortcuts = buildShortcuts(from: finalModules) }
                                applyGenderDefaults(gender: savedGender)
                                createPendingHabits()
                                // Pré-prompt contextuel : les habitudes viennent d'être créées,
                                // l'utilisateur comprend pourquoi on demande les notifications.
                                showNotifPrePrompt = true
                            }
                        )
                        .transition(stepTransition)
                    default:
                        EmptyView()
                    }
                }
                .ignoresSafeArea(.keyboard)
            }
        }
        .alert("Rappels d'habitudes", isPresented: $showNotifPrePrompt) {
            Button("Activer") {
                Task {
                    let granted = await NotificationManager.shared.requestAuthorization()
                    if granted {
                        NotificationManager.shared.scheduleWeeklyBilan()
                    }
                    onboardingDone = true
                }
            }
            Button("Plus tard", role: .cancel) {
                onboardingDone = true
            }
        } message: {
            Text("Tes habitudes sont prêtes. Active les notifications pour recevoir tes rappels au bon moment de la journée.")
        }
        .fullScreenCover(isPresented: $showQuickStart) {
            NavigationStack {
                QuickStartView {
                    // Le service a déjà set onboardingDone = true — juste refresh l'@AppStorage.
                    onboardingDone = true
                    showQuickStart = false
                }
            }
        }
        .fullScreenCover(isPresented: $showAuthModal) {
            NavigationStack {
                AuthView(isModal: true, initialMode: .login)
            }
        }
    }
}

// MARK: - Étape 0 : Bienvenue

struct OnboardingWelcome: View {
    let onNext: () -> Void
    var onQuickStart: (() -> Void)? = nil
    var onSignIn: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 0) {
            Spacer()

            VStack(spacing: 24) {
                ZStack {
                    Circle()
                        .fill(Color.accentColor.opacity(0.1))
                        .frame(width: 104, height: 104)
                    Image(systemName: "infinity")
                        .font(.system(size: 46, weight: .bold))
                        .foregroundStyle(Color.accentColor)
                }

                VStack(spacing: 12) {
                    Text("Bienvenue sur Re:solve")
                        .font(AppFont.sans(size: 32, weight: .black))
                        .multilineTextAlignment(.center)
                    Text("Ton système personnel pour tout\norganiser et progresser chaque jour.")
                        .font(AppFont.body(size: 14, weight: .regular))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(4)
                }
            }

            Spacer()

            VStack(spacing: 12) {
                if let onQuickStart {
                    Button(action: onQuickStart) {
                        HStack(spacing: 8) {
                            Image(systemName: "bolt.fill").font(.system(size: 13, weight: .bold))
                            Text("Démarrage express — 30 sec")
                                .font(AppFont.sans(size: 15, weight: .black))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(RoundedRectangle(cornerRadius: 14).fill(Color.accentColor))
                        .foregroundStyle(.white)
                    }
                }
                OnboardingButton(label: onQuickStart == nil ? "Commencer" : "Configuration détaillée",
                                 enabled: true, action: onNext)

                if let onSignIn {
                    Button(action: onSignIn) {
                        HStack(spacing: 4) {
                            Text("Tu as déjà un compte ?")
                                .font(AppFont.body(size: 13, weight: .regular))
                                .foregroundStyle(Theme.textSecondary)
                            Text("Se connecter")
                                .font(AppFont.body(size: 13, weight: .bold))
                                .foregroundStyle(Color.accentColor)
                        }
                        .padding(.vertical, 6)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.bottom, 42)
        }
        .padding(.horizontal, Theme.padWide)
    }
}

// MARK: - Étape 1 : Prénom + Genre

struct OnboardingName: View {
    @Binding var name: String
    @Binding var gender: String
    let onNext: () -> Void
    @FocusState private var focused: Bool

    private var canContinue: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && !gender.isEmpty
    }

    private let genderOptions: [(label: String, value: String, icon: String, color: Color)] = [
        ("Femme",  "femme",  "person.fill",       Color(hex: 0xE85D9A)),
        ("Homme",  "homme",  "person.fill",       Color(hex: 0x3CB2E0)),
        ("Autre",  "autre",  "person.fill.questionmark", Color(hex: 0x9B6CF1)),
    ]

    var body: some View {
        VStack(spacing: 0) {
            Spacer()

            VStack(spacing: 28) {
                // Prénom
                VStack(spacing: 10) {
                    Text("Comment tu t'appelles ?")
                        .font(.system(.title2, weight: .bold))
                        .multilineTextAlignment(.center)
                    Text("Pour personnaliser ton expérience.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                TextField("Ton prénom…", text: $name)
                    .font(.title3.weight(.medium))
                    .multilineTextAlignment(.center)
                    .padding(.vertical, 16)
                    .padding(.horizontal, 20)
                    .raisedSurface(RoundedRectangle(cornerRadius: Theme.radiusSmall, style: .continuous))
                    .focused($focused)
                    .onSubmit { if canContinue { onNext() } }
                    .submitLabel(.done)

                // Genre
                VStack(spacing: 10) {
                    Text("Tu es…")
                        .font(.system(.headline))
                        .foregroundStyle(.secondary)

                    HStack(spacing: 10) {
                        ForEach(genderOptions, id: \.value) { opt in
                            Button {
                                withAnimation(.spring(duration: 0.2)) { gender = opt.value }
                                Haptics.tap()
                            } label: {
                                VStack(spacing: 8) {
                                    Image(systemName: opt.icon)
                                        .font(.title2.weight(.semibold))
                                        .foregroundStyle(gender == opt.value ? .white : opt.color)
                                        .frame(width: 52, height: 52)
                                        .background(
                                            gender == opt.value ? opt.color : opt.color.opacity(0.12),
                                            in: RoundedRectangle(cornerRadius: Theme.radiusSmall, style: .continuous)
                                        )
                                    Text(opt.label)
                                        .font(.footnote.weight(gender == opt.value ? .semibold : .regular))
                                        .foregroundStyle(gender == opt.value ? .primary : .secondary)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .raisedSurface(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .stroke(gender == opt.value ? opt.color : Color.clear, lineWidth: 2)
                                )
                                .scaleEffect(gender == opt.value ? 1.03 : 1.0)
                                .animation(.spring(duration: 0.2), value: gender)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            Spacer()

            OnboardingButton(label: "Continuer", enabled: canContinue, action: onNext)
                .padding(.bottom, 52)
        }
        .padding(.horizontal, Theme.padWide)
        .task {
            // Attendre que la transition (320ms) soit terminée avant d'ouvrir le clavier
            try? await Task.sleep(for: .milliseconds(650))
            focused = true
        }
    }
}

// MARK: - Étape 2 : Contexte hormonal (femme / autre uniquement)

struct OnboardingHormonalContext: View {
    @Binding var hasCycle: Bool
    @Binding var hormonalContext: String
    let onNext: () -> Void

    private let contextOptions: [(id: String, label: String, icon: String)] = [
        ("natural",      "Cycle naturel",          "waveform.path.ecg"),
        ("pill",         "Pilule contraceptive",   "pills.fill"),
        ("iud_hormonal", "Stérilet hormonal",      "cross.circle.fill"),
        ("pcos",         "SOPK",                   "exclamationmark.triangle.fill"),
        ("endometriosis","Endométriose",            "heart.slash.fill"),
        ("menopause",    "Ménopause / Péri",        "sun.max.fill"),
        ("no_cycle",     "Pas de cycle",            "xmark.circle.fill"),
    ]

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            VStack(spacing: 28) {
                VStack(spacing: 10) {
                    Text("Ton contexte hormonal")
                        .font(.system(.title2, weight: .bold))
                        .multilineTextAlignment(.center)
                    Text("Pour adapter tes recommandations nutrition, fitness et suppléments au plus près de ta réalité.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(4)
                }

                VStack(spacing: 10) {
                    ForEach(contextOptions, id: \.id) { opt in
                        Button {
                            hormonalContext = opt.id
                            hasCycle = (opt.id != "no_cycle" && opt.id != "menopause")
                            Haptics.tap()
                        } label: {
                            HStack(spacing: 14) {
                                Image(systemName: opt.icon)
                                    .font(.callout.weight(.semibold))
                                    .foregroundStyle(hormonalContext == opt.id ? .white : Color(hex: 0xE85D9A))
                                    .frame(width: 38, height: 38)
                                    .background(
                                        hormonalContext == opt.id ? Color(hex: 0xE85D9A) : Color(hex: 0xE85D9A).opacity(0.1),
                                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    )
                                Text(opt.label)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(hormonalContext == opt.id ? .primary : .secondary)
                                Spacer()
                                if hormonalContext == opt.id {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(Color(hex: 0xE85D9A))
                                        .font(.title3)
                                        .contentTransition(.symbolEffect(.replace))
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .raisedSurface(RoundedRectangle(cornerRadius: Theme.radiusSmall, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: Theme.radiusSmall, style: .continuous)
                                    .stroke(hormonalContext == opt.id ? Color(hex: 0xE85D9A) : Color.clear, lineWidth: 1.5)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            Spacer()
            VStack(spacing: 10) {
                OnboardingButton(label: "Continuer", enabled: !hormonalContext.isEmpty, action: onNext)
                Button("Préférer ne pas répondre") {
                    hormonalContext = "undisclosed"
                    hasCycle = false
                    onNext()
                }
                .font(.footnote.weight(.medium))
                .foregroundStyle(.secondary)
                .buttonStyle(.plain)
            }
            .padding(.bottom, 52)
        }
        .padding(.horizontal, Theme.padWide)
    }
}

// MARK: - Profil de vie

enum LifeProfile: String, CaseIterable, Identifiable {
    case student, employee, entrepreneur, athlete, retired, jobseeker, custom
    var id: String { rawValue }

    var label: String {
        switch self {
        case .student:      return "Étudiant"
        case .employee:     return "Salarié"
        case .entrepreneur: return "Entrepreneur"
        case .athlete:      return "Sportif"
        case .retired:      return "Retraité"
        case .jobseeker:    return "En recherche"
        case .custom:       return "Personnalisé"
        }
    }

    var icon: String {
        switch self {
        case .student:      return "graduationcap.fill"
        case .employee:     return "briefcase.fill"
        case .entrepreneur: return "flame.fill"
        case .athlete:      return "figure.run"
        case .retired:      return "sun.max.fill"
        case .jobseeker:    return "magnifyingglass"
        case .custom:       return "slider.horizontal.3"
        }
    }

    var color: Color {
        switch self {
        case .student:      return Color(hex: 0x9B6CF1)
        case .employee:     return Color(hex: 0x3CB2E0)
        case .entrepreneur: return Color(hex: 0xE0A23C)
        case .athlete:      return Color(hex: 0xF1746C)
        case .retired:      return Color(hex: 0x4CC38A)
        case .jobseeker:    return Color(hex: 0x618EF1)
        case .custom:       return Color(hex: 0x6D6A63)
        }
    }

    // Modules prioritaires selon le profil
    var priorityModules: [AppCategory] {
        switch self {
        case .student:      return [.learning, .productivity, .sleep, .fitness, .mind]
        case .employee:     return [.productivity, .fitness, .finance, .sleep, .mind]
        case .entrepreneur: return [.productivity, .finance, .invest, .career, .fitness]
        case .athlete:      return [.fitness, .nutrition, .sleep, .mind]
        case .retired:      return [.mind, .fitness, .social, .sleep, .looks]
        case .jobseeker:    return [.career, .learning, .productivity, .mind, .finance]
        case .custom:       return []
        }
    }

    // Heure de sport recommandée (pour notifications)
    var sportHour: Int {
        switch self {
        case .student:      return 17
        case .employee:     return 18
        case .entrepreneur: return 7
        case .athlete:      return 9
        case .retired:      return 10
        case .jobseeker:    return 16
        case .custom:       return 18
        }
    }
}

// MARK: - Étape 2 : Profil de vie

struct OnboardingLifeProfile: View {
    @Binding var selected: LifeProfile?
    let onNext: () -> Void
    private let cols = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            VStack(spacing: 24) {
                VStack(spacing: 10) {
                    Text("Ton profil de vie")
                        .font(.system(.title2, weight: .bold))
                        .multilineTextAlignment(.center)
                    Text("Ça aide à adapter les recommandations et les horaires à ta réalité.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }

                LazyVGrid(columns: cols, spacing: 12) {
                    ForEach(LifeProfile.allCases) { profile in
                        Button { selected = profile } label: {
                            VStack(spacing: 10) {
                                Image(systemName: profile.icon)
                                    .font(.title3.weight(.semibold))
                                    .foregroundStyle(selected == profile ? .white : profile.color)
                                Text(profile.label)
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(selected == profile ? .white : .primary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 20)
                            .background(
                                selected == profile
                                ? profile.color
                                : profile.color.opacity(0.08),
                                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .stroke(
                                        selected == profile ? Color.clear : profile.color.opacity(0.2),
                                        lineWidth: 1.5
                                    )
                            )
                            .scaleEffect(selected == profile ? 0.97 : 1.0)
                            .animation(.spring(response: 0.2), value: selected)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            Spacer()
            OnboardingButton(label: "Continuer", enabled: selected != nil, action: onNext)
                .padding(.bottom, 52)
        }
        .padding(.horizontal, Theme.padWide)
    }
}

// MARK: - Étape 3 : Objectif (ancienne étape 2)

struct OnboardingGoalStep: View {
    @Binding var selected: Set<OnboardingGoal>
    let onNext: () -> Void
    private let cols = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                Text("Quels sont tes objectifs ?")
                    .font(.system(.title3, weight: .bold))
                    .multilineTextAlignment(.center)
                Text("Sélectionne tout ce qui te correspond.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, Theme.padWide)
            .padding(.bottom, 24)

            LazyVGrid(columns: cols, spacing: 12) {
                ForEach(OnboardingGoal.allCases) { g in
                    GoalCard(goal: g, isSelected: selected.contains(g)) {
                        withAnimation(.spring(duration: 0.2)) {
                            if selected.contains(g) { selected.remove(g) } else { selected.insert(g) }
                        }
                        Haptics.tap()
                    }
                }
            }
            .padding(.horizontal, 22)

            Spacer()

            OnboardingButton(
                label: selected.isEmpty ? "Continuer" : "Continuer (\(selected.count))",
                enabled: !selected.isEmpty,
                action: onNext
            )
            .padding(.horizontal, Theme.padWide)
            .padding(.bottom, 52)
            .animation(.spring(duration: 0.2), value: selected.count)
        }
    }
}

struct GoalCard: View {
    let goal: OnboardingGoal
    let isSelected: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            VStack(spacing: 12) {
                Image(systemName: goal.icon)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(isSelected ? .white : goal.color)
                    .frame(width: 54, height: 54)
                    .background(
                        isSelected ? goal.color : goal.color.opacity(0.12),
                        in: RoundedRectangle(cornerRadius: Theme.radiusSmall, style: .continuous)
                    )
                Text(goal.label)
                    .font(.footnote.weight(.medium))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(isSelected ? .primary : .secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 18)
            .raisedSurface(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(isSelected ? Color.accentColor : Color.clear, lineWidth: 2)
            )
            .scaleEffect(isSelected ? 1.02 : 1.0)
            .animation(.spring(duration: 0.2), value: isSelected)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Étape 3 : Centres d'intérêt

struct OnboardingInterests: View {
    @Binding var selected: Set<AppCategory>
    @Binding var priorities: [AppCategory]
    let onNext: () -> Void
    @State private var refusedPriority = false
    private let cols = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                Text("Qu'est-ce qui t'intéresse ?")
                    .font(.system(.title3, weight: .bold))
                    .multilineTextAlignment(.center)
                Text("Sélectionne autant que tu veux.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, Theme.padWide)
            .padding(.bottom, 20)

            ScrollView(showsIndicators: false) {
                LazyVGrid(columns: cols, spacing: 10) {
                    ForEach(AppCategory.allCases) { cat in
                        InterestChip(category: cat, isSelected: selected.contains(cat)) {
                            if selected.contains(cat) {
                                selected.remove(cat)
                                priorities.removeAll { $0 == cat }
                            } else {
                                selected.insert(cat)
                            }
                            Haptics.tap()
                        }
                    }
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 12)

                if !selected.isEmpty { prioritiesPicker }
            }

            OnboardingButton(
                label: selected.isEmpty ? "Passer" : "Continuer (\(selected.count))",
                enabled: true,
                action: onNext
            )
            .padding(.horizontal, Theme.padWide)
            .padding(.bottom, 52)
            .animation(.spring(duration: 0.2), value: selected.count)
        }
    }

    /// Parmi les interets, les 3 domaines autour desquels l'accueil s'organise.
    private var prioritiesPicker: some View {
        let ordered = AppCategory.allCases.filter { selected.contains($0) }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Tes 3 priorités")
                    .font(.headline)
                Spacer()
                Text("\(priorities.count)/\(PriorityDomains.maxCount)")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("\(priorities.count) sur 3 choisies")
            }
            Text(refusedPriority
                 ? "Tu as déjà 3 priorités. Retire-en une pour en choisir une autre."
                 : "Touche l'étoile des domaines qui comptent le plus. L'accueil sera organisé autour d'eux, modifiable ensuite dans le Profil.")
                .font(.caption)
                .foregroundStyle(refusedPriority ? Theme.warning : .secondary)
                .fixedSize(horizontal: false, vertical: true)
            FlowLayout(spacing: 8, lineSpacing: 8) {
              ForEach(ordered) { cat in
                let on = priorities.contains(cat)
                Button {
                    let r = PriorityDomains.toggle(cat, in: priorities)
                    refusedPriority = r.refused
                    if r.refused { Haptics.warning() } else { priorities = r.list; Haptics.tap() }
                } label: {
                    Label(PriorityDomains.shortTitle(cat), systemImage: on ? "star.fill" : "star")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(on ? cat.tint : .primary)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .glassControl(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(cat.title)
                .accessibilityValue(on ? "Prioritaire" : "Non prioritaire")
              }
            }
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 16)
    }
}

struct InterestChip: View {
    let category: AppCategory
    let isSelected: Bool
    let onTap: () -> Void

    private var shortLabel: String {
        category.title.components(separatedBy: " & ").first?
            .components(separatedBy: " ").first ?? category.title
    }

    var body: some View {
        Button(action: onTap) {
            VStack(spacing: 6) {
                Image(systemName: category.icon)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(isSelected ? .white : category.tint)
                    .frame(width: 42, height: 42)
                    .background(
                        isSelected ? category.tint : category.tint.opacity(0.12),
                        in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                    )
                Text(shortLabel)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .raisedSurface(RoundedRectangle(cornerRadius: 13, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .stroke(isSelected ? category.tint : Color.clear, lineWidth: 1.5)
            )
            .scaleEffect(isSelected ? 1.03 : 1.0)
            .animation(.spring(duration: 0.2), value: isSelected)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Étape 4 : Heure de réveil

struct OnboardingWakeTime: View {
    @Binding var hour: Int
    @Binding var minute: Int
    let onNext: () -> Void

    private var timeDate: Binding<Date> {
        Binding(
            get: {
                var c = Calendar.current.dateComponents([.year, .month, .day], from: .now)
                c.hour = hour; c.minute = minute
                return Calendar.current.date(from: c) ?? .now
            },
            set: { d in
                let c = Calendar.current.dateComponents([.hour, .minute], from: d)
                hour = c.hour ?? 7; minute = c.minute ?? 0
            }
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer()

            VStack(spacing: 32) {
                VStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(Theme.warning.opacity(0.1))
                            .frame(width: 80, height: 80)
                        Image(systemName: "sunrise.fill")
                            .font(.system(size: 36, weight: .semibold))
                            .foregroundStyle(Theme.warning)
                    }

                    VStack(spacing: 10) {
                        Text("À quelle heure tu te lèves ?")
                            .font(.system(.title3, weight: .bold))
                            .multilineTextAlignment(.center)
                        Text("On activera ton réveil malin à cette heure.\nTu pourras le changer à tout moment.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .lineSpacing(4)
                    }
                }

                DatePicker("", selection: timeDate, displayedComponents: .hourAndMinute)
                    .adaptiveWheelDatePicker()
                    .labelsHidden()
                    .frame(maxWidth: .infinity)
                    .environment(\.locale, Locale(identifier: "fr_FR"))
            }

            Spacer()

            VStack(spacing: 12) {
                OnboardingButton(label: "Activer mon réveil à \(String(format: "%02d:%02d", hour, minute))", enabled: true, action: onNext)
                Button("Passer cette étape") {
                    onNext()
                }
                .font(.footnote.weight(.medium))
                .foregroundStyle(.secondary)
                .buttonStyle(.plain)
            }
            .padding(.bottom, 52)
        }
        .padding(.horizontal, Theme.padWide)
    }
}


// MARK: - Étape 5 & 6 (OnboardingResults, ModuleQuestion, OnboardingModuleSetup) → extraits dans LifeOS/Core/OnboardingResultsAndSetup.swift


// MARK: - Bouton CTA commun

struct OnboardingButton: View {
    let label: String
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(AppFont.sans(size: 16, weight: .black))
                .foregroundStyle(enabled ? .white : .secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(
                    enabled ? Color.accentColor : Color.primary.opacity(0.08),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                )
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}
