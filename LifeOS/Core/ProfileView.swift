import SwiftUI
import SwiftData
import WidgetKit
import UIKit

struct OrbitSatellite: Identifiable {
    let category: AppCategory
    let progress: Double?
    var id: String { category.rawValue }
}

struct ProfileView: View {
    @AppStorage(AppStorageKeys.appTheme) private var appThemeRaw = AppTheme.defaultRaw
    @AppStorage(AppStorageKeys.appPalette) private var appPaletteRaw = AppPalette.defaultRaw
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(AppStorageKeys.secondTab) private var secondTabRaw = SecondTab.wakeup.rawValue
    @AppStorage(AppStorageKeys.userName) private var name = ""
    @AppStorage(AppStorageKeys.stepGoal) private var stepGoal = 10000
    @AppStorage(AppStorageKeys.waterGoal) private var waterGoal = 2500
    @AppStorage(AppStorageKeys.kcalGoal) private var kcalGoal = 2200
    @AppStorage(AppStorageKeys.proteinGoal) private var proteinGoal = 150
    @AppStorage(AppStorageKeys.fastTarget) private var fastTarget = 16
    @AppStorage(AppStorageKeys.budgetGoal) private var budgetGoal = 1500
    @AppStorage(AppStorageKeys.glassesGoal) private var glassesGoal = 8
    @AppStorage(AppStorageKeys.focusMinGoal) private var focusMinGoal = 90
    @AppStorage(AppStorageKeys.socialMaxMin) private var socialMaxMin = 60
    @AppStorage(AppStorageKeys.hiddenGoalIDsRaw) private var hiddenGoalIDsRaw = ""
    @AppStorage(AppStorageKeys.goalEndDatesRaw) private var goalEndDatesRaw = "{}"
    @AppStorage(AppStorageKeys.profileHiddenRaw) private var profileHiddenRaw = ""
    @AppStorage(AppStorageKeys.profilePinnedRaw) private var profilePinnedRaw = ""
    @AppStorage(AppStorageKeys.wakeupEnabled) private var wakeupEnabled = false
    @AppStorage(AppStorageKeys.wakeupHour) private var wakeupHour = 7
    @AppStorage(AppStorageKeys.wakeupMinute) private var wakeupMinute = 0
    @AppStorage(AppStorageKeys.sportHour) private var sportHour = 18
    @AppStorage(AppStorageKeys.bedHour) private var bedHour = 23
    @AppStorage(AppStorageKeys.bedMinute) private var bedMinute = 0
    @AppStorage(AppStorageKeys.recommendedModules) private var recommendedModulesRaw = ""
    @AppStorage(AppStorageKeys.isAuthenticated) private var isAuthenticated = false
    @AppStorage(AppStorageKeys.userEmail) private var userEmail = ""
    @AppStorage(AppStorageKeys.authProvider) private var authProvider = "email"
    @AppStorage(AppStorageKeys.userDisplayName) private var userDisplayName = ""
    @Query private var foods: [FoodEntry]
    @Query private var waters: [WaterEntry]
    @Query private var habits: [Habit]
    @Environment(\.modelContext) private var ctx
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var showLogoutConfirmation = false
    @State private var showAccountSheet = false
    @State private var showAuthModal = false

    @State private var steps = 0
    @State private var healthConnected = false
    @State private var showGoalEditor = false
    @State private var showPriorityDomains = false
    @State private var showPhotoStudio = false
    @State private var showNotificationSettings = false
    @State private var showSoundHaptics = false
    @State private var showCustomReminders = false
    @State private var showWakeupDetail = false
    @State private var showBriefing = false
    @State private var appeared = false
    @State private var showOnboardingReset = false
    @State private var showServerConfig = false
    @State private var showExportSheet = false
    @State private var showCoachDebug = false
    @State private var showDataDeletion = false
    @State private var showFAQ = false
    @State private var showMemoryHub = false
    @State private var showLanguagePicker = false
    @State private var appLockEnabled = AppLock.shared.isEnabled
    @State private var energyScore: EnergyScore.Result?
    @State private var energyParts: [EnergyScore.Part] = []
    @State private var facet = 0
    @Namespace private var facetNS
    @ObservedObject private var serverStatus = ServerStatusMonitor.shared

    private var recommendedModules: [AppCategory] {
        recommendedModulesRaw.split(separator: ",").compactMap { AppCategory(rawValue: String($0)) }
    }
    private var kcalToday: Int  { foods.caloriesToday }
    private var waterToday: Int { waters.mlToday }
    private var habitsDone: Int { habits.filter { h in h.completions.contains { Calendar.current.isDateInToday($0.date) } }.count }

    // MARK: - Life Score (eau 25 % + kcal 25 % + habitudes 30 % + pas 20 %)

    private var waterRatio: Double { min(1, Double(waterToday) / Double(max(1, waterGoal))) }
    private var kcalRatio: Double  { min(1, Double(kcalToday) / Double(max(1, kcalGoal))) }
    private var habitRatio: Double { habits.isEmpty ? 0 : min(1, Double(habitsDone) / Double(habits.count)) }
    private var stepRatio: Double  { min(1, Double(steps) / Double(max(1, stepGoal))) }
    private var lifeScore: Int {
        Int((waterRatio * 0.25 + kcalRatio * 0.25 + habitRatio * 0.30 + stepRatio * 0.20) * 100)
    }
    private var habitsWeekCount: Int {
        let cal = Calendar.current
        guard let start = cal.date(byAdding: .day, value: -6, to: cal.startOfDay(for: .now)) else { return 0 }
        return habits.reduce(0) { $0 + $1.completions.filter { $0.date >= start }.count }
    }

    private func habitCompletionRate(on date: Date) -> Double {
        guard !habits.isEmpty else { return 0 }
        let done = habits.filter { h in h.completions.contains { Calendar.current.isDate($0.date, inSameDayAs: date) } }.count
        return Double(done) / Double(habits.count)
    }

    private var weekDelta: Int? {
        let cal = Calendar.current
        let todayStart = cal.startOfDay(for: .now)
        guard let weekStart = cal.date(byAdding: .day, value: -6, to: todayStart),
              let prevStart = cal.date(byAdding: .day, value: -13, to: todayStart) else { return nil }
        let thisWeek = habits.reduce(0) { $0 + $1.completions.filter { $0.date >= weekStart }.count }
        let lastWeek = habits.reduce(0) { $0 + $1.completions.filter { $0.date >= prevStart && $0.date < weekStart }.count }
        guard lastWeek > 0 else { return nil }
        return Int(Double(thisWeek - lastWeek) / Double(lastWeek) * 100)
    }

    private var activeNotifCount: Int {
        let mods = recommendedModules
        var n = 1
        if mods.contains(.sleep) || mods.contains(.fitness) || mods.contains(.mind) { n += 1 }
        if mods.contains(.fitness) { n += 1 }
        if mods.contains(.nutrition) { n += 1 }
        if mods.contains(.productivity) || mods.contains(.fitness) || mods.contains(.mind) || mods.contains(.sleep) { n += 1 }
        if mods.contains(.sleep) { n += 1 }
        return n
    }

    private var alarmRingsNextDay: Bool {
        guard wakeupEnabled else { return false }
        let cal = Calendar.current
        let h = cal.component(.hour, from: .now)
        let m = cal.component(.minute, from: .now)
        return wakeupHour < h || (wakeupHour == h && wakeupMinute <= m)
    }

    // MARK: - Identité
    private var effectiveName: String {
        if !name.isEmpty { return name }
        if !userDisplayName.isEmpty { return userDisplayName }
        return ""
    }
    private var displayName: String {
        effectiveName.isEmpty ? "Mon profil" : effectiveName.prefix(1).uppercased() + effectiveName.dropFirst()
    }
    private var userInitial: String {
        effectiveName.isEmpty ? "L" : String(effectiveName.prefix(1)).uppercased()
    }
    private var accountDisplayName: String {
        effectiveName.isEmpty ? "Mon Compte" : effectiveName
    }
    /// Etat reel du compte et du stockage (voir AccountStatus): plus aucun libelle
    /// deduit de champs herites.
    private var account: AccountStatus.Account {
        AccountStatus.account(isAuthenticated: isAuthenticated, provider: authProvider, email: userEmail)
    }
    private var storage: AccountStatus.Storage { AccountStatus.storage(syncActive: LocalStore.syncActive) }
    private var accountEmailDisplay: String {
        if case .online = account, !userEmail.isEmpty { return userEmail }
        return "\(AccountStatus.label(account)) · \(storage.title.lowercased())"
    }
    private var greeting: String {
        switch Calendar.current.component(.hour, from: .now) {
        case 5..<12: return "Bonjour"
        case 12..<18: return "Bon après-midi"
        default: return "Bonsoir"
        }
    }

    // MARK: - Satellites

    private var orbitSatellites: [OrbitSatellite] {
        quickAccessModules.map { cat in
            let progress: Double?
            switch cat {
            case .nutrition:    progress = kcalRatio
            case .fitness:      progress = stepRatio
            case .productivity: progress = habitRatio
            default:            progress = nil
            }
            return OrbitSatellite(category: cat, progress: progress)
        }
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Profil")
                .font(.system(size: 40, weight: .black))
                .textCase(.uppercase)
                .kerning(-1)
            Text(effectiveName.isEmpty ? "VOTRE ESPACE PERSONNEL" : "ESPACE PERSONNEL · \(effectiveName.uppercased())")
                .monoLabel(11)
                .foregroundStyle(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
    }

    // MARK: - Body

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 24) {
                    header
                        .staggered(0, appeared: appeared)

                    OrbitHero(
                        displayName: displayName,
                        initial: userInitial,
                        greeting: greeting,
                        score: lifeScore,
                        streak: EngagementTracker.shared.consecutiveDays,
                        totalDays: EngagementTracker.shared.totalDays,
                        habitsWeek: habitsWeekCount,
                        satellites: orbitSatellites,
                        appeared: appeared,
                        pinnedIDs: Set(profilePinnedRaw.split(separator: ",").map(String.init)),
                        onPin: { cat in
                            withAnimation(.spring(duration: 0.38, bounce: 0.1)) { pinGoal(cat.rawValue) }
                        },
                        onHide: { cat in
                            withAnimation(.spring(duration: 0.38, bounce: 0.1)) { toggleHideGoal(cat.rawValue) }
                        }
                    )
                    .staggered(1, appeared: appeared)

                    if !hiddenGoals.isEmpty {
                        restoreHiddenButton
                    }

                    facetBar
                        .staggered(2, appeared: appeared)

                    facetContent
                        .staggered(3, appeared: appeared)
                        .scrollFade()
                }
                .padding(.horizontal, Theme.pad)
                .padding(.top, 8)
                .padding(.bottom, 80)
            }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Haptics.tap()
                        showAccountSheet = true
                    } label: {
                        HStack(spacing: 6) {
                            Text(userInitial)
                                .font(AppFont.sans(size: 13, weight: .bold))
                                .foregroundStyle(Color.accentColor)
                                .frame(width: 32, height: 32)
                                .background(Color.accentColor.opacity(0.18), in: Circle())
                        }
                    }
                    .accessibilityLabel("Mon Compte")
                }
            }
            .scrollContentBackground(.hidden)
            .onAppear { appeared = true }
            .task {
                if await HealthService.shared.requestAuthorization() {
                    healthConnected = true
                    steps = await HealthService.shared.cachedStepsToday()
                }
                let explained = EnergyScore.todayExplained(ctx)
                energyScore = explained?.result
                energyParts = explained?.parts ?? []
            }
            .sheet(isPresented: $showPriorityDomains) {
                NavigationStack { PriorityDomainsEditor() }
            }
            .sheet(isPresented: $showPhotoStudio) {
                NavigationStack { PhotoWidgetStudioView() }
            }
            .sheet(isPresented: $showGoalEditor) {
                GoalEditorSheet(
                    stepGoal: $stepGoal, waterGoal: $waterGoal,
                    kcalGoal: $kcalGoal, proteinGoal: $proteinGoal,
                    fastTarget: $fastTarget, budgetGoal: $budgetGoal,
                    glassesGoal: $glassesGoal, focusMinGoal: $focusMinGoal,
                    socialMaxMin: $socialMaxMin,
                    hiddenGoalIDsRaw: $hiddenGoalIDsRaw,
                    goalEndDatesRaw: $goalEndDatesRaw
                )
            }
            .sheet(isPresented: $showCustomReminders) {
                NavigationStack { NotificationsSettingsView() }
            }
            .sheet(isPresented: $showSoundHaptics) {
                NavigationStack { SoundHapticsSettingsView() }
            }
            .sheet(isPresented: $showNotificationSettings) {
                NotificationSettingsSheet(
                    modules: recommendedModules,
                    sportHour: $sportHour,
                    bedHour: $bedHour,
                    bedMinute: $bedMinute,
                    wakeupHour: $wakeupHour,
                    wakeupMinute: $wakeupMinute
                )
            }
            .sheet(isPresented: $showWakeupDetail) {
                WakeUpPersonalizationSheet(
                    hour: $wakeupHour, minute: $wakeupMinute,
                    enabled: $wakeupEnabled, modulesRaw: $recommendedModulesRaw,
                    onSchedule: scheduleWakeupAlarm
                )
            }
            .fullScreenCover(isPresented: $showBriefing) {
                DailyBriefingView(modules: recommendedModules)
            }
            .sheet(isPresented: $showExportSheet) {
                DataExportSheet()
            }
            .sheet(isPresented: $showDataDeletion) {
                DataDeletionSheet()
            }
            .sheet(isPresented: $showFAQ) {
                NavigationStack { FAQView() }
            }
            .sheet(isPresented: $showMemoryHub) {
                NavigationStack { MemoryHubView() }
            }
            .sheet(isPresented: $showLanguagePicker) {
                LanguagePickerSheet()
            }
            #if DEBUG
            .sheet(isPresented: $showCoachDebug) {
                CoachExpertisePreviewSheet()
            }
            .sheet(isPresented: $showServerConfig) {
                ServerConfigView {
                    showServerConfig = false
                    serverStatus.pingNow()
                }
            }
            #endif
            .alert("Se déconnecter", isPresented: $showLogoutConfirmation) {
                Button("Annuler", role: .cancel) { }
                Button("Se déconnecter", role: .destructive) {
                    showAccountSheet = false
                    showAuthModal = false
                    userEmail = ""
                    userDisplayName = ""
                    authProvider = ""
                    isAuthenticated = false
                    Haptics.success()
                }
            } message: {
                Text("Voulez-vous vraiment vous déconnecter de votre compte Re:solve ?")
            }
            .sheet(isPresented: $showAccountSheet) {
                NavigationStack {
                    AccountDetailSheet(
                        name: $name,
                        userDisplayName: $userDisplayName,
                        userEmail: $userEmail,
                        authProvider: $authProvider,
                        isAuthenticated: $isAuthenticated,
                        onShowAuth: {
                            showAccountSheet = false
                            showAuthModal = true
                        },
                        onLogout: {
                            showAccountSheet = false
                            showLogoutConfirmation = true
                        }
                    )
                }
            }
            .sheet(isPresented: $showAuthModal) {
                AuthView(isModal: true)
            }
            .navigationDestination(for: AppCategory.self) { $0.destination }
        }
    }

    // MARK: - Facettes

    private var facetBar: some View {
        HStack(alignment: .top, spacing: 28) {
            facetTab(0, "01", "Pulse")
            facetTab(1, "02", "Contrôle")
            Spacer()
        }
        .padding(.horizontal, 4)
        .sensoryFeedback(.selection, trigger: facet)
    }

    private func facetTab(_ idx: Int, _ code: String, _ title: String) -> some View {
        Button {
            withAnimation(.spring(duration: 0.4, bounce: 0.15)) { facet = idx }
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(code)
                    .monoLabel(9)
                    .foregroundStyle(facet == idx ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.tertiary))
                Text(title)
                    .font(.system(size: facetTitleSize, weight: .black))
                    .textCase(.uppercase)
                    .kerning(-0.3)
                    .foregroundStyle(facet == idx ? Color.primary : Color.secondary.opacity(0.45))
                    .minimumScaleFactor(0.75)
                    .lineLimit(1)
                ZStack {
                    if facet == idx {
                        Capsule()
                            .fill(Color.accentColor)
                            .frame(height: 3)
                            .matchedGeometryEffect(id: "facetline", in: facetNS)
                    } else {
                        Color.clear.frame(height: 3)
                    }
                }
            }
        }
        .buttonStyle(LifeOSPressStyle())
        .accessibilityLabel("Section \(title)")
        .accessibilityAddTraits(facet == idx ? [.isSelected, .isButton] : [.isButton])
        .accessibilitySortPriority(facet == idx ? 10 : 5)
    }

    // Dynamic Type — la facette Pulse/Contrôle reste lisible en Larger Text.
    @ScaledMetric(relativeTo: .title2) private var facetTitleSize: CGFloat = 20

    @ViewBuilder private var facetContent: some View {
        if facet == 0 {
            VStack(spacing: 24) {
                weekCard
                habitsSection
                myGoalsButton   // Loop 26 — accès rapide "Mes objectifs"
            }
            .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
        } else {
            VStack(spacing: 24) {
                accountCard
                settingsSection
                wakeupCompact
                ProfileCoachCard()
                myGoalsButton
                appearanceSection
                syncDevicesSection
            }
            .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
        }
    }

    /// Loop 26 — accès rapide à MyGoalsView depuis Profil.
    @State private var showMyGoals = false
    private var myGoalsButton: some View {
        Button {
            showMyGoals = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "target")
                    .font(.title2)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Mes objectifs")
                        .font(.body.weight(.medium))
                        .foregroundStyle(.primary)
                    Text("Suivre tes plans en cours et leur progression")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .foregroundStyle(.tertiary)
                    .font(.footnote)
            }
            .padding()
            .raisedSurface(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 20)
        .sheet(isPresented: $showMyGoals) {
            MyGoalsView()
        }
    }

    private var restoreHiddenButton: some View {
        Button {
            withAnimation(.spring(duration: 0.38, bounce: 0.1)) { profileHiddenRaw = "" }
        } label: {
            Text("Afficher \(hiddenGoals.count) module\(hiddenGoals.count > 1 ? "s" : "") masqué\(hiddenGoals.count > 1 ? "s" : "")")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .surface(radius: 16)
        }
        .buttonStyle(LifeOSPressStyle())
    }

    // MARK: - Ma semaine

    private var weekCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Ma semaine")
                    .font(.system(size: 20, weight: .black))
                    .textCase(.uppercase)
                    .kerning(-0.3)
                Spacer()
                if let delta = weekDelta {
                    let up = delta >= 0
                    HStack(spacing: 3) {
                        Image(systemName: up ? "arrow.up.right" : "arrow.down.right")
                            .font(.system(size: 9, weight: .bold))
                        Text("\(up ? "+" : "")\(delta) %")
                            .font(.system(size: 11, weight: .bold).monospacedDigit())
                    }
                    .foregroundStyle(up ? Color(hex: 0x4CC38A) : Color(hex: 0xF1746C))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background((up ? Color(hex: 0x4CC38A) : Color(hex: 0xF1746C)).opacity(0.20), in: Capsule())
                }
            }
            .padding(.horizontal, 4)

            weekCardBody
        }
    }

    @ViewBuilder private var weekCardBody: some View {
        let cal = Calendar.current
        let todayStart = cal.startOfDay(for: .now)
        VStack(alignment: .leading, spacing: 14) {
            if habits.isEmpty {
                Text("Crée des habitudes pour suivre ta progression semaine par semaine.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
            } else {
                HStack(alignment: .bottom, spacing: 10) {
                    ForEach(0..<7, id: \.self) { i in
                        let date = cal.date(byAdding: .day, value: i - 6, to: todayStart) ?? todayStart
                        let rate = habitCompletionRate(on: date)
                        let isToday = i == 6
                        VStack(spacing: 6) {
                            ZStack(alignment: .bottom) {
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(Color.primary.opacity(0.05))
                                    .frame(height: 56)
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(rate >= 1 ? Color(hex: 0x4CC38A) : Color.accentColor.opacity(isToday ? 1 : 0.45))
                                    .frame(height: appeared ? max(5, 56 * rate) : 5)
                                    .animation(
                                        reduceMotion ? .easeOut(duration: 0.2)
                                                     : .spring(duration: 0.7, bounce: 0.15).delay(Double(i) * 0.05 + 0.15),
                                        value: appeared
                                    )
                            }
                            Text(date.formatted(.dateTime.weekday(.narrow)))
                                .font(.system(size: 10, weight: isToday ? .bold : .medium))
                                .foregroundStyle(isToday ? .primary : .secondary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }

            if let score = energyScore?.score {
                Rectangle()
                    .fill(Color.primary.opacity(0.06))
                    .frame(height: 1)
                HStack(spacing: 8) {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(energyColor(score))
                    Text("Énergie")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                    Spacer()
                    if let label = energyScore?.label {
                        Text(label)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    Text("\(score)/100")
                        .font(.system(size: 13, weight: .black, design: .monospaced))
                        .foregroundStyle(energyColor(score))
                }
                // Un score affiche dit ce qu'il a lu, de quand, et ce qui manque.
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(energyParts) { part in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Image(systemName: part.used ? "checkmark.circle.fill" : "circle.dashed")
                                .font(.system(size: 10))
                                .foregroundStyle(part.used ? Theme.success : Color.secondary)
                            Text("\(part.name) : \(part.detail)")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                    }
                    if let c = energyScore?.coverage {
                        Text("Calculé sur \(Int((c * 100).rounded())) % des critères.")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(16)
        .surface()
    }

    private func energyColor(_ score: Int?) -> Color {
        switch score ?? 0 {
        case 75...: return Color(hex: 0x4CC38A)
        case 50..<75: return Color(hex: 0xE0A23C)
        default: return Color(hex: 0xF1746C)
        }
    }

    // MARK: - Mes habitudes

    private var activeHabits: [Habit] {
        habits.filter { !$0.isArchived && !$0.isPending }
    }

    private var habitsSection: some View {
        let active = activeHabits
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Mes habitudes")
                    .font(.system(size: 20, weight: .black))
                    .textCase(.uppercase)
                    .kerning(-0.3)
                if !active.isEmpty {
                    Spacer()
                    Text("\(habitsDone)/\(active.count) aujourd'hui")
                        .monoLabel(10)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 4)

            if active.isEmpty {
                habitsEmptyState
                    .transition(.opacity)
            } else {
                VStack(spacing: 8) {
                    ForEach(active) { habit in
                        habitRow(habit)
                    }
                }
                .transition(.opacity)
            }
        }
    }

    private func habitRow(_ habit: Habit) -> some View {
        let cal = Calendar.current
        let done = habit.completions.contains { cal.isDateInToday($0.date) }
        let color = Color(hex: UInt(habit.colorHex))
        let streak = habitStreak(habit)
        return Button {
            withAnimation(.spring(duration: 0.32, bounce: 0.25)) {
                toggleHabit(habit)
            }
            let gen = UIImpactFeedbackGenerator(style: done ? .light : .medium)
            gen.impactOccurred()
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(done ? color : color.opacity(0.12))
                        .frame(width: 34, height: 34)
                    Image(systemName: done ? "checkmark" : habit.icon)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(done ? .white : color)
                        .scaleEffect(done ? 1.0 : 0.92)
                }
                .animation(.spring(duration: 0.35, bounce: 0.3), value: done)
                Text(habit.name)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.primary)
                    .strikethrough(done, color: .secondary)
                    .lineLimit(1)
                Spacer()
                if streak > 0 {
                    HStack(spacing: 3) {
                        Image(systemName: "flame.fill")
                            .font(.system(size: 10, weight: .bold))
                        Text("\(streak)j")
                            .font(.system(size: 11, weight: .bold).monospacedDigit())
                    }
                    .foregroundStyle(Color(hex: 0xE0A23C))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color(hex: 0xE0A23C).opacity(0.20), in: Capsule())
                }
            }
            .padding(12)
            .surface(radius: 14)
        }
        .buttonStyle(LifeOSPressStyle())
        .accessibilityLabel(done ? "\(habit.name) — validée aujourd'hui" : "Valider \(habit.name)")
    }

    private func toggleHabit(_ habit: Habit) {
        let cal = Calendar.current
        if let existing = habit.completions.first(where: { cal.isDateInToday($0.date) }) {
            habit.completions.removeAll { $0.id == existing.id }
            ctx.delete(existing)
        } else {
            let completion = HabitCompletion(date: .now)
            habit.completions.append(completion)
        }
        do { try ctx.save() } catch { AppLog.data.error("ProfileView toggleHabit save failed: \(error.localizedDescription, privacy: .public)") }
    }

    /// Une seule regle de serie pour tout l'app : les jours non actifs ne cassent pas
    /// la serie (audit du 1er oct.). Ce calcul local la cassait chaque jour de repos.
    private func habitStreak(_ habit: Habit) -> Int { ProductivityRules.habitStreak(habit) }

    private var habitsEmptyState: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(Color.accentColor.opacity(0.10))
                    .frame(width: 64, height: 64)
                Image(systemName: "checkmark.circle")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(Color.accentColor.opacity(0.75))
            }
            VStack(spacing: 6) {
                Text("Aucune habitude")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.primary)
                Text("Ajoute-en une depuis Productivité.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            NavigationLink(value: AppCategory.productivity) {
                HStack(spacing: 6) {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 12, weight: .semibold))
                    Text("Ouvrir Productivité")
                        .font(.system(size: 13, weight: .semibold))
                }
                .foregroundStyle(Color.accentColor)
                .frame(minHeight: 44)
                .padding(.horizontal, 20)
                .background(Color.accentColor.opacity(0.1), in: Capsule())
            }
            .buttonStyle(LifeOSPressStyle())
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
        .surface()
    }

    // MARK: - Modules (épingler / masquer)

    private var hiddenGoals: Set<String> {
        Set(profileHiddenRaw.split(separator: ",").map(String.init))
    }

    private func toggleHideGoal(_ key: String) {
        var hidden = hiddenGoals
        if hidden.contains(key) { hidden.remove(key) } else { hidden.insert(key) }
        profileHiddenRaw = hidden.joined(separator: ",")
    }

    private func pinGoal(_ key: String) {
        var pinned = Set(profilePinnedRaw.split(separator: ",").map(String.init))
        if pinned.contains(key) { pinned.remove(key) } else { pinned.insert(key) }
        profilePinnedRaw = pinned.joined(separator: ",")
    }

    private var quickAccessModules: [AppCategory] {
        let base = recommendedModules.isEmpty
            ? [AppCategory.nutrition, .fitness, .productivity, .mind]
            : recommendedModules
        let pinned = Set(profilePinnedRaw.split(separator: ",").map(String.init))
        let visible = base.filter { !hiddenGoals.contains($0.rawValue) }
        let ordered = visible.enumerated().sorted { l, r in
            let lp = pinned.contains(l.element.rawValue)
            let rp = pinned.contains(r.element.rawValue)
            if lp != rp { return lp }
            return l.offset < r.offset
        }.map(\.element)
        return Array(ordered.prefix(6))
    }

    // MARK: - Réveil compact

    private var wakeupCompact: some View {
        let accentColor = Color.accentColor
        return VStack(spacing: 0) {
            HStack(spacing: 14) {
                Button { showWakeupDetail = true } label: {
                    HStack(spacing: 14) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(accentColor.opacity(0.14))
                                .frame(width: 44, height: 44)
                            Image(systemName: "alarm.fill")
                                .font(.system(size: 17, weight: .bold))
                                .foregroundStyle(accentColor)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Réveil")
                                .monoLabel(10)
                                .foregroundStyle(.secondary)
                            HStack(alignment: .lastTextBaseline, spacing: 5) {
                                Text(String(format: "%02d:%02d", wakeupHour, wakeupMinute))
                                    .font(.system(size: 24, weight: .black, design: .monospaced))
                                    .foregroundStyle(wakeupEnabled ? .primary : .secondary)
                                    .contentTransition(.numericText())
                                    .animation(.spring(duration: 0.38, bounce: 0.1), value: wakeupHour)
                                    .animation(.spring(duration: 0.38, bounce: 0.1), value: wakeupMinute)
                                if alarmRingsNextDay {
                                    Text("demain")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                .buttonStyle(LifeOSPressStyle())
                Spacer()
                Toggle("", isOn: $wakeupEnabled)
                    .tint(accentColor)
                    .labelsHidden()
                    .onChange(of: wakeupEnabled) { _, on in
                        if on { scheduleWakeupAlarm() }
                        else { NotificationManager.shared.cancel(id: "lifeos.wakeup") }
                    }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Rectangle()
                .fill(Color.primary.opacity(0.06))
                .frame(height: 1)

            Button { showBriefing = true } label: {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(accentColor.opacity(0.14))
                            .frame(width: 36, height: 36)
                        Image(systemName: "sunrise.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(accentColor)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Lancer ma journée")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.primary)
                        Text("Briefing vocal + priorités")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .buttonStyle(LifeOSPressStyle())
        }
        .surface(radius: 20)
    }

    // MARK: - Paramètres

    private var settingsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Réglages")
                .font(.system(size: 20, weight: .black))
                .textCase(.uppercase)
                .kerning(-0.3)
                .padding(.horizontal, 4)
            VStack(spacing: 0) {
                settingsRow(icon: "person.crop.circle.fill", iconColor: Color.accentColor,
                            label: "Mon Compte & Profil") {
                    HStack(spacing: 6) {
                        Text(accountDisplayName)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.tertiary)
                    }
                } action: {
                    showAccountSheet = true
                }
                Rectangle().fill(Color.primary.opacity(0.06)).frame(height: 1).padding(.leading, 50)
                settingsRow(icon: "heart.fill", iconColor: Color(hex: 0xF1746C),
                            label: healthConnected ? "Apple Santé connecté" : "Connecter Apple Santé") {
                    if healthConnected {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Color(hex: 0x4CC38A))
                    } else {
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.tertiary)
                    }
                } action: {
                    Task {
                        let result = await HealthService.shared.requestAuthorization()
                        withAnimation(.spring(duration: 0.38, bounce: 0.1)) { healthConnected = result }
                    }
                }
                Rectangle().fill(Color.primary.opacity(0.06)).frame(height: 1).padding(.leading, 50)
                settingsRow(icon: "bell.fill", iconColor: Color(hex: 0xE0A23C), label: "Gérer mes rappels") {
                    HStack(spacing: 6) {
                        Text("\(activeNotifCount)")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(Color(hex: 0xE0A23C), in: Capsule())
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.tertiary)
                    }
                } action: {
                    showNotificationSettings = true
                }
                Rectangle().fill(Color.primary.opacity(0.06)).frame(height: 1).padding(.leading, 50)
                // Les objectifs creent des rappels tout seuls (GoalPlanExecutor)
                // et le seul ecran capable de les lister, modifier ou
                // supprimer n'etait relie a RIEN. L'utilisateur recevait donc
                // des notifications qu'il ne pouvait ni voir ni eteindre.
                settingsRow(icon: "bell.badge.fill", iconColor: Color(hex: 0xE0A23C),
                            label: "Mes rappels personnalisés") {
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.tertiary)
                } action: {
                    showCustomReminders = true
                }
                Rectangle().fill(Color.primary.opacity(0.06)).frame(height: 1).padding(.leading, 50)
                settingsRow(icon: "speaker.wave.2.fill", iconColor: Color(hex: 0x5B8DEF),
                            label: "Sons & vibrations") {
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.tertiary)
                } action: {
                    showSoundHaptics = true
                }
                Rectangle().fill(Color.primary.opacity(0.06)).frame(height: 1).padding(.leading, 50)
                settingsRow(icon: "slider.horizontal.3", iconColor: Color.accentColor, label: "Modifier mes objectifs") {
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.tertiary)
                } action: {
                    showGoalEditor = true
                }
                Rectangle().fill(Color.primary.opacity(0.06)).frame(height: 1).padding(.leading, 50)
                settingsRow(icon: "star.circle.fill", iconColor: Color.accentColor, label: "Mes 3 domaines prioritaires") {
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.tertiary)
                } action: {
                    showPriorityDomains = true
                }
                Rectangle().fill(Color.primary.opacity(0.06)).frame(height: 1).padding(.leading, 50)
                settingsRow(icon: "photo.on.rectangle.angled", iconColor: Color.accentColor, label: "Widgets photo") {
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.tertiary)
                } action: {
                    showPhotoStudio = true
                }
                #if DEBUG
                Rectangle().fill(Color.primary.opacity(0.06)).frame(height: 1).padding(.leading, 50)
                settingsRow(icon: "text.magnifyingglass", iconColor: Color(hex: 0x9B6CF1), label: "Coach — inspecter contexte") {
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.tertiary)
                } action: {
                    showCoachDebug = true
                }
                #endif
                Rectangle().fill(Color.primary.opacity(0.06)).frame(height: 1).padding(.leading, 50)
                settingsRow(icon: "infinity", iconColor: Color.accentColor, label: "Coach — serveur") {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(serverStatus.dotColor == .clear ? Color.secondary.opacity(0.3) : serverStatus.dotColor)
                            .frame(width: 8, height: 8)
                        Text(serverStatus.isOnline == true ? "En ligne" : serverStatus.isOnline == false ? "Hors ligne" : "…")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(serverStatus.isOnline == true ? Theme.success : serverStatus.isOnline == false ? Theme.warning : Color.secondary)
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.tertiary)
                    }
                } action: {
                    #if DEBUG
                    showServerConfig = true
                    #else
                    serverStatus.pingNow()
                    #endif
                }
                if AppLock.shared.isAvailable {
                    Rectangle().fill(Color.primary.opacity(0.06)).frame(height: 1).padding(.leading, 50)
                    settingsRow(icon: "faceid", iconColor: Color(hex: 0x4CC38A),
                                label: "Verrouiller avec \(AppLock.shared.biometryLabel)") {
                        Text(appLockEnabled ? "Activé" : "Désactivé")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(appLockEnabled ? Color(hex: 0x4CC38A) : .secondary)
                    } action: {
                        if appLockEnabled {
                            AppLock.shared.isEnabled = false
                            withAnimation(.spring(duration: 0.38, bounce: 0.1)) { appLockEnabled = false }
                        } else {
                            Task {
                                if await AppLock.shared.enableAfterAuth() {
                                    withAnimation(.spring(duration: 0.38, bounce: 0.1)) { appLockEnabled = true }
                                }
                            }
                        }
                    }
                }
                Rectangle().fill(Color.primary.opacity(0.06)).frame(height: 1).padding(.leading, 50)
                settingsRow(icon: "square.and.arrow.up", iconColor: Color(hex: 0x5B8DEF),
                            label: "Exporter mes données") {
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.tertiary)
                } action: {
                    showExportSheet = true
                }
                Rectangle().fill(Color.primary.opacity(0.06)).frame(height: 1).padding(.leading, 50)
                settingsRow(icon: "globe", iconColor: Color(hex: 0x3CB2E0),
                            label: "Langue de l'app") {
                    HStack(spacing: 6) {
                        Text(LanguageForcer.current.label)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.tertiary)
                    }
                } action: {
                    showLanguagePicker = true
                }
                Rectangle().fill(Color.primary.opacity(0.06)).frame(height: 1).padding(.leading, 50)
                settingsRow(icon: "brain.head.profile", iconColor: Color(hex: 0x9B6CF1),
                            label: "Mémoire du coach") {
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.tertiary)
                } action: {
                    showMemoryHub = true
                }
                Rectangle().fill(Color.primary.opacity(0.06)).frame(height: 1).padding(.leading, 50)
                settingsRow(icon: "lock.shield.fill", iconColor: Color(hex: 0x6C7BF1),
                            label: "Mes données et confidentialité") {
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.tertiary)
                } action: {
                    showDataDeletion = true
                }
                Rectangle().fill(Color.primary.opacity(0.06)).frame(height: 1).padding(.leading, 50)
                settingsRow(icon: "questionmark.circle.fill", iconColor: Color(hex: 0x9B6CF1),
                            label: "Aide et support") {
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.tertiary)
                } action: {
                    showFAQ = true
                }
            }
            .surface()

            Button { showOnboardingReset = true } label: {
                Text("Refaire l'onboarding")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color(hex: 0xF1746C))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(Color(hex: 0xF1746C).opacity(0.24))
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
            .buttonStyle(LifeOSPressStyle())
            .confirmationDialog("Réinitialiser le profil ?", isPresented: $showOnboardingReset, titleVisibility: .visible) {
                Button("Recommencer", role: .destructive) {
                    let ud = UserDefaults.standard
                    for key in ["onboardingDone", "userName", "userGender", "onboardingGoalsRaw",
                                "recommendedModules", "wakeupEnabled", "wakeupHour", "wakeupMinute",
                                "wakeupRepeatDays", "wakeupMessage", "snoozeMinutes",
                                "stepGoal", "kcalGoal", "waterGoal", "proteinGoal",
                                "fastTarget", "budgetGoal", "glassesGoal", "focusMinGoal", "socialMaxMin",
                                "hiddenGoalIDsRaw", "goalEndDatesRaw",
                                "profileHiddenRaw", "profilePinnedRaw"] {
                        ud.removeObject(forKey: key)
                    }
                }
                Button("Annuler", role: .cancel) { }
            } message: {
                Text("Toutes tes préférences seront supprimées.")
            }

            HStack {
                let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
                let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "27"
                Text("Re:solve \(v) (Build \(b)) · Données stockées localement")
                    .font(.caption).foregroundStyle(.tertiary)
                Spacer()
                Text("\(AppCategory.allCases.count) modules").font(.caption).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 4)
        }
    }

    // MARK: Apparence
    //
    // Deux choix independants (luminosite, palette) et leurs quatre combinaisons en
    // apercu vivant. Changer d'apparence ne reconstruit aucune vue : les couleurs sont
    // dynamiques (trait clair/sombre + trait palette), donc la navigation, les
    // formulaires ouverts et les seances en cours restent en place.

    private var themeSelection: Binding<AppTheme> {
        Binding(get: { AppTheme.resolved(appThemeRaw) }, set: { applyTheme($0) })
    }

    private var paletteSelection: Binding<AppPalette> {
        Binding(get: { AppPalette.resolved(appPaletteRaw) },
                set: { appPaletteRaw = $0.rawValue })   // widgets : synchronises par LifeOSApp
    }

    private func applyTheme(_ theme: AppTheme) {
        guard appThemeRaw != theme.rawValue else { return }   // archive -> reecrit proprement
        appThemeRaw = theme.rawValue
        UserDefaults(suiteName: "group.com.chifandco.lifeos")?
            .set(theme.accentHex, forKey: "widget_accent_hex")
        WidgetCenter.shared.reloadAllTimelines()
    }

    private var appearanceSection: some View {
        let followsDevice = AppTheme.resolved(appThemeRaw) == .system
        let current = AppearanceLook.current(themeRaw: appThemeRaw, paletteRaw: appPaletteRaw,
                                             deviceScheme: colorScheme)
        return VStack(alignment: .leading, spacing: 12) {
            Text("Apparence")
                .font(.system(size: 20, weight: .black))
                .textCase(.uppercase)
                .kerning(-0.3)
                .padding(.horizontal, 4)
            VStack(alignment: .leading, spacing: 12) {
                AppearanceLookPreviewGrid(current: current, followsDevice: followsDevice) { look in
                    applyTheme(look.theme)
                    appPaletteRaw = look.palette.rawValue
                }
                Divider().opacity(0.4)
                Text("Luminosité")
                    .font(AppFont.body(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
                GlassSegmented(selection: themeSelection,
                               options: AppTheme.selectable.map { .init(value: $0, title: $0.brightnessLabel, symbol: $0.symbol) },
                               accessibilityTitle: "Luminosité")
                Text("Couleurs")
                    .font(AppFont.body(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
                GlassSegmented(selection: paletteSelection,
                               options: AppPalette.allCases.map { .init(value: $0, title: $0.label, symbol: $0.symbol) },
                               accessibilityTitle: "Couleurs")
                Text("Luminosité et couleurs se règlent séparément : quatre apparences. Neutre retire les couleurs de l'interface, pas celles de tes photos. Toucher une vignette fixe le clair ou le sombre ; « Suivre l'appareil » rend la main au réglage de l'appareil.")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                Label("Réglé sur cet appareil. La synchronisation entre appareils arrivera avec les comptes.",
                      systemImage: "iphone")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                Divider().opacity(0.4)
                Picker("Deuxième onglet", selection: $secondTabRaw) {
                    ForEach(SecondTab.allCases) { t in
                        Label(t.label, systemImage: t.icon).tag(t.rawValue)
                    }
                }
                .pickerStyle(.menu)
                Text("L'onglet entre Accueil et Catégories. Le Réveil reste dans Sommeil s'il n'est plus un onglet.")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(16)
            .surface()
        }
    }

    private var syncDevicesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Compte & Synchronisation")
                .font(.system(size: 20, weight: .black))
                .textCase(.uppercase)
                .kerning(-0.3)
                .padding(.horizontal, 4)

            VStack(spacing: 14) {
                // User Account Info
                Button {
                    Haptics.tap()
                    showAccountSheet = true
                } label: {
                    HStack(spacing: 12) {
                        ZStack {
                            Circle()
                                .fill(Color.accentColor.opacity(0.12))
                                .frame(width: 40, height: 40)
                            if authProvider == "google" {
                                Image("google_logo")
                                    .resizable()
                                    .scaledToFit()
                                    .frame(width: 20, height: 20)
                            } else if authProvider == "facebook" {
                                Image("facebook_logo")
                                    .resizable()
                                    .scaledToFit()
                                    .frame(width: 22, height: 22)
                            } else if authProvider == "apple" {
                                Image(systemName: "apple.logo")
                                    .font(.system(size: 18, weight: .bold))
                                    .foregroundStyle(Color.accentColor)
                            } else {
                                Image(systemName: "person.crop.circle.fill")
                                    .font(.system(size: 18, weight: .bold))
                                    .foregroundStyle(Color.accentColor)
                            }
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Text(accountDisplayName)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text(accountEmailDisplay)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        Spacer()

                        if account == .local {
                            Button {
                                Haptics.tap()
                                showAuthModal = true
                            } label: {
                                Text("Se connecter")
                                    .font(.caption.bold())
                                    .foregroundStyle(Color.accentColor)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(Color.accentColor.opacity(0.12), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        } else {
                            Button {
                                Haptics.warning()
                                showLogoutConfirmation = true
                            } label: {
                                Text("Déconnexion")
                                    .font(.caption.bold())
                                    .foregroundStyle(Theme.danger)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(Theme.danger.opacity(0.12), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .buttonStyle(.plain)

                Divider().opacity(0.5)

                HStack(spacing: 12) {
                    Image(systemName: storage.synced ? "icloud.fill" : "iphone")
                        .font(.system(size: 22))
                        .foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Stockage")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.primary)
                        Text(storage.title)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }

                Text(storage.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(16)
            .surface()
        }
    }

    private func settingsRow<T: View>(icon: String, iconColor: Color, label: String,
                                      @ViewBuilder trailing: () -> T, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .bold)).foregroundStyle(iconColor)
                    .frame(width: 30, height: 30)
                    .background(iconColor.opacity(0.22), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                Text(label).font(.system(size: 15, weight: .regular)).foregroundStyle(.primary)
                Spacer()
                trailing()
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
        }
        .buttonStyle(LifeOSPressStyle())
    }

    private func scheduleWakeupAlarm() {
        Task {
            guard await NotificationManager.shared.requestAuthorization() else { return }
            NotificationManager.shared.scheduleAlarm(
                hour: wakeupHour,
                minute: wakeupMinute,
                userName: name
            )
            let timeString = String(format: "%02d:%02d", wakeupHour, wakeupMinute)
            if #available(iOS 16.1, *) {
                await AlarmLiveActivityManager.shared.startScheduled(alarmTimeString: timeString)
            }
        }
    }

    // MARK: - Account Card

    private var accountCard: some View {
        Button {
            Haptics.tap()
            showAccountSheet = true
        } label: {
            HStack(spacing: 16) {
                ZStack {
                    Circle()
                        .fill(Color.accentColor.opacity(0.18))
                        .frame(width: 56, height: 56)
                    Text(userInitial)
                        .font(AppFont.sans(size: 24, weight: .black))
                        .foregroundStyle(Color.accentColor)

                    // Provider badge in bottom-right corner
                    ZStack {
                        Circle().fill(Color.clear).raisedSurface(Circle())
                            .frame(width: 22, height: 22)
                            .shadow(color: .black.opacity(0.12), radius: 2)

                        if authProvider == "google" {
                            Image("google_logo")
                                .resizable()
                                .scaledToFit()
                                .frame(width: 13, height: 13)
                        } else if authProvider == "facebook" {
                            Image("facebook_logo")
                                .resizable()
                                .scaledToFit()
                                .frame(width: 14, height: 14)
                        } else if authProvider == "apple" {
                            Image(systemName: "apple.logo")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.primary)
                        } else {
                            Image(systemName: "person.crop.circle.fill")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                    .offset(x: 20, y: 20)
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(accountDisplayName)
                            .font(AppFont.sans(size: 17, weight: .black))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        if case .online = account {
                            Text("Connecté")
                                .font(AppFont.body(size: 10, weight: .bold))
                                .foregroundStyle(Theme.success)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Theme.success.opacity(0.15), in: Capsule())
                        } else {
                            Text("Invité")
                                .font(AppFont.body(size: 10, weight: .bold))
                                .foregroundStyle(Theme.warning)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Theme.warning.opacity(0.15), in: Capsule())
                        }
                    }

                    Text(accountEmailDisplay)
                        .font(AppFont.body(size: 12, weight: .regular))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    HStack(spacing: 4) {
                        Image(systemName: storage.synced ? "icloud.fill" : "iphone")
                            .font(.system(size: 10))
                            .foregroundStyle(Color.accentColor)
                        Text(storage.synced ? "Synchronisé avec iCloud" : "Données sur cet appareil")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, 1)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.tertiary)
            }
            .padding(16)
            .surface(radius: 20)
        }
        .buttonStyle(LifeOSPressStyle())
    }
}

// MARK: - AccountDetailSheet

struct AccountDetailSheet: View {
    @Binding var name: String
    @Binding var userDisplayName: String
    @Binding var userEmail: String
    @Binding var authProvider: String
    @Binding var isAuthenticated: Bool
    var onShowAuth: () -> Void
    var onLogout: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var editedName = ""
    @State private var isEditingName = false

    private var account: AccountStatus.Account {
        AccountStatus.account(isAuthenticated: isAuthenticated, provider: authProvider, email: userEmail)
    }

    private var initial: String {
        let n = name.isEmpty ? userDisplayName : name
        return n.isEmpty ? "L" : String(n.prefix(1)).uppercased()
    }

    private var providerLabel: String {
        // Un fournisseur reste d'une ancienne version n'est pas une connexion.
        guard account != .local else { return "Mode local" }
        switch authProvider.lowercased() {
        case "apple": return "Apple ID"
        case "google": return "Google"
        case "facebook": return "Facebook"
        case "email": return "Email / Mot de passe"
        default: return "Mode Invité"
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                // Large Avatar & Status
                VStack(spacing: 10) {
                    ZStack {
                        Circle()
                            .fill(Color.accentColor.opacity(0.15))
                            .frame(width: 80, height: 80)
                        Text(initial)
                            .font(AppFont.sans(size: 36, weight: .bold))
                            .foregroundStyle(Color.accentColor)

                        ZStack {
                            Circle().fill(Color.clear).raisedSurface(Circle())
                                .frame(width: 28, height: 28)
                                .shadow(color: .black.opacity(0.12), radius: 2)

                            if authProvider == "google" {
                                Image("google_logo")
                                    .resizable()
                                    .scaledToFit()
                                    .frame(width: 16, height: 16)
                            } else if authProvider == "facebook" {
                                Image("facebook_logo")
                                    .resizable()
                                    .scaledToFit()
                                    .frame(width: 18, height: 18)
                            } else if authProvider == "apple" {
                                Image(systemName: "apple.logo")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(.primary)
                            } else {
                                Image(systemName: "person.crop.circle.fill")
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        .offset(x: 28, y: 28)
                    }
                    .padding(.top, 10)

                    Text(name.isEmpty ? (userDisplayName.isEmpty ? "Utilisateur Re:solve" : userDisplayName) : name)
                        .font(.title2.bold())
                        .foregroundStyle(.primary)

                    Text(account == .local ? "Aucun compte en ligne" : userEmail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 6) {
                        let online: Bool = { if case .online = account { return true } else { return false } }()
                        Circle()
                            .fill(online ? Theme.success : Theme.warning)
                            .frame(width: 8, height: 8)
                        Text(AccountStatus.label(account))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(online ? Theme.success : Theme.warning)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(
                        (account == .local ? Theme.warning : Theme.success).opacity(0.12),
                        in: Capsule()
                    )
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)

                // Section Identité
                VStack(alignment: .leading, spacing: 10) {
                    Text("INFORMATIONS DU COMPTE")
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)

                    VStack(spacing: 0) {
                        HStack {
                            Text("Prénom / Nom")
                                .font(.body)
                            Spacer()
                            if isEditingName {
                                TextField("Ton prénom", text: $editedName)
                                    .textFieldStyle(.glass(icon: "person"))
                                    .frame(maxWidth: 160)
                                    .onSubmit {
                                        if !editedName.trimmingCharacters(in: .whitespaces).isEmpty {
                                            name = editedName.trimmingCharacters(in: .whitespaces)
                                            userDisplayName = name
                                        }
                                        isEditingName = false
                                    }
                                Button("OK") {
                                    if !editedName.trimmingCharacters(in: .whitespaces).isEmpty {
                                        name = editedName.trimmingCharacters(in: .whitespaces)
                                        userDisplayName = name
                                    }
                                    isEditingName = false
                                }
                                .font(.caption.bold())
                                .buttonStyle(LifeOSGlassButtonStyle(prominent: true))
                            } else {
                                Text(name.isEmpty ? userDisplayName : name)
                                    .foregroundStyle(.secondary)
                                Button {
                                    editedName = name.isEmpty ? userDisplayName : name
                                    isEditingName = true
                                } label: {
                                    Image(systemName: "pencil")
                                        .font(.caption)
                                        .foregroundStyle(Color.accentColor)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(14)

                        Divider().opacity(0.5)

                        HStack {
                            Text("Fournisseur d'accès")
                                .font(.body)
                            Spacer()
                            HStack(spacing: 6) {
                                if authProvider == "google" {
                                    Image("google_logo").resizable().scaledToFit().frame(width: 14, height: 14)
                                } else if authProvider == "facebook" {
                                    Image("facebook_logo").resizable().scaledToFit().frame(width: 14, height: 14)
                                } else if authProvider == "apple" {
                                    Image(systemName: "apple.logo").font(.system(size: 12, weight: .bold))
                                }
                                Text(providerLabel)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(14)

                        Divider().opacity(0.5)

                        HStack {
                            Text("Email")
                                .font(.body)
                            Spacer()
                            Text(userEmail.isEmpty ? "Non renseigné" : userEmail)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .padding(14)
                    }
                    .raisedSurface(RoundedRectangle(cornerRadius: 16, style: .continuous), .nested)
                }

                // Section Stockage & Confidentialité
                VStack(alignment: .leading, spacing: 10) {
                    Text("STOCKAGE & CONFIDENTIALITÉ")
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)

                    VStack(spacing: 12) {
                        HStack(spacing: 12) {
                            Image(systemName: "internaldrive.fill")
                                .font(.system(size: 24))
                                .foregroundStyle(Color.primary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Stockage local (SwiftData)")
                                    .font(.subheadline.weight(.semibold))
                                Text("Toutes vos données restent sur cet appareil")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text("Local & Privé")
                                .font(.caption2.bold())
                                .foregroundStyle(Color.primary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .raisedSurface(Capsule(), .nested)
                        }
                        .padding(.bottom, 4)

                        Divider().opacity(0.5)

                        #if targetEnvironment(macCatalyst)
                        let isMac = true
                        let isPhone = false
                        let isPad = false
                        #else
                        let isMac = false
                        let isPhone = UIDevice.current.userInterfaceIdiom == .phone
                        let isPad = UIDevice.current.userInterfaceIdiom == .pad
                        #endif

                        HStack(spacing: 12) {
                            deviceItem(icon: "iphone", name: "iPhone", status: isPhone ? "Cet appareil" : "—", isCurrent: isPhone)
                            deviceItem(icon: "applewatch", name: "Watch", status: "—", isCurrent: false)
                            deviceItem(icon: "ipad", name: "iPad", status: isPad ? "Cet appareil" : "—", isCurrent: isPad)
                            deviceItem(icon: "laptopcomputer", name: "Mac", status: isMac ? "Cet appareil" : "—", isCurrent: isMac)
                        }
                    }
                    .padding(16)
                    .raisedSurface(RoundedRectangle(cornerRadius: 16, style: .continuous), .nested)
                }

                // Actions
                VStack(spacing: 10) {
                    if account == .local {
                        Button {
                            onShowAuth()
                        } label: {
                            HStack {
                                Image(systemName: "link.badge.plus")
                                Text("Gérer le profil local")
                                    .font(.body.weight(.semibold))
                            }
                            .frame(maxWidth: .infinity)
                            .frame(height: 50)
                            .glassControl(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .foregroundStyle(Theme.textPrimary)
                        }
                        .buttonStyle(.plain)
                    } else {
                        Button {
                            onShowAuth()
                        } label: {
                            HStack {
                                Image(systemName: "arrow.left.arrow.right")
                                Text("Changer de compte")
                                    .font(.body.weight(.medium))
                            }
                            .frame(maxWidth: .infinity)
                            .frame(height: 48)
                            .background(Color.primary.opacity(0.06))
                            .foregroundStyle(.primary)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)

                        Button {
                            onLogout()
                        } label: {
                            HStack {
                                Image(systemName: "rectangle.portrait.and.arrow.right")
                                Text("Se déconnecter")
                                    .font(.body.weight(.semibold))
                            }
                            .frame(maxWidth: .infinity)
                            .frame(height: 48)
                            .background(Theme.danger.opacity(0.12))
                            .foregroundStyle(Theme.danger)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, 8)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 16)
        }
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("Mon Compte")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Fermer") { dismiss() }
            }
        }
    }

    private func deviceItem(icon: String, name: String, status: String, isCurrent: Bool) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 18))
                .foregroundStyle(isCurrent ? Color.accentColor : .primary)
                .frame(width: 34, height: 34)
                .background(isCurrent ? Color.accentColor.opacity(0.15) : Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            Text(name)
                .font(.system(size: 10, weight: .semibold))
                .lineLimit(1)
            Text(status)
                .font(.system(size: 8))
                .foregroundStyle(isCurrent ? Color.accentColor : .secondary)
        }
        .frame(maxWidth: .infinity)
    }
}


// MARK: - OrbitHero → extrait dans LifeOS/Core/OrbitHero.swift
