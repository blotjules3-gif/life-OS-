import SwiftUI
import SwiftData
import Contacts

extension ShapeStyle where Self == Color { static var socialTint: Color { AppCategory.social.tint } }

// MARK: - Hub Social


// MARK: - CRM

struct CRMView: View {
    @Environment(\.modelContext) private var ctx
    @Query(sort: \Contact.name) private var contacts: [Contact]
    @State private var showAdd = false
    @State private var showImport = false
    @State private var editingNotes: Contact?
    private var overdue: [Contact] { contacts.filter { $0.isOverdue } }

    var body: some View {
        ZStack {
            Theme.background
            ScrollView {
                VStack(spacing: 14) {
                    if !overdue.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            SectionHeader(title: "À recontacter", subtitle: "Tu n'as pas donné de nouvelles")
                            ForEach(overdue) { c in contactRow(c, highlight: true) }
                        }.card()
                    }
                    if contacts.isEmpty {
                        EmptyState(icon: "person.2", title: "Aucun contact", message: "Ajoute les gens qui comptent et la fréquence à laquelle tu veux garder le lien.")
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            SectionHeader(title: "Tous mes contacts")
                            ForEach(contacts) { c in contactRow(c, highlight: false) }
                        }
                    }
                }.padding(Theme.pad)
            }
        }
        .navigationTitle("CRM personnel").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { showAdd = true } label: { Label("Nouveau contact", systemImage: "plus") }
                    Button { showImport = true } label: { Label("Importer depuis Contacts", systemImage: "person.crop.circle.badge.plus") }
                } label: { Image(systemName: "plus") }
            }
        }
        .sheet(isPresented: $showAdd) { ContactEditor() }
        .sheet(item: $editingNotes) { ContactNotesEditor(contact: $0) }
        .sheet(isPresented: $showImport) { ContactImportSheet(existingNames: Set(contacts.map(\.name))) { imported in
            for c in imported { ctx.insert(c) }
        }}
    }
    private func contactRow(_ c: Contact, highlight: Bool) -> some View {
        HStack {
            Circle().fill(Color.socialTint.opacity(0.2)).frame(width: 40, height: 40)
                .overlay(Text(String(c.name.prefix(1)).uppercased()).bold().foregroundStyle(.socialTint))
            VStack(alignment: .leading) {
                Text(c.name).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.textPrimary)
                if let last = c.lastSeen { Text("Vu \(last, style: .relative)").font(.caption).foregroundStyle(highlight ? Theme.warning : Theme.textSecondary) }
                else { Text("Jamais marqué").font(.caption).foregroundStyle(Theme.warning) }
                // Les notes etaient enregistrees puis jamais montrees: perdues
                // pour l'utilisateur.
                if !c.notes.isEmpty { Text(c.notes).font(.caption).foregroundStyle(Theme.textSecondary).lineLimit(2) }
            }
            Spacer()
            Button { c.lastSeen = Date(); Haptics.tap() } label: { Image(systemName: "checkmark.message.fill").foregroundStyle(.socialTint) }.accessibilityLabel("Marquer contacté")
        }
        .card(padding: 12)
        .contextMenu {
            Button { editingNotes = c } label: { Label("Notes", systemImage: "note.text") }
            Button(role: .destructive) {
                // Le rappel annuel d'anniversaire survivait au contact et
                // sonnait chaque annee pour toujours.
                NotificationManager.shared.cancel(id: ReminderIDs.birthday(name: c.name, birthday: c.birthday))
                ctx.delete(c)
            } label: { Label("Supprimer", systemImage: "trash") }
        }
    }
}

/// Lire et modifier les notes d'un contact existant.
struct ContactNotesEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var contact: Contact
    var body: some View {
        NavigationStack {
            Form {
                TextField("Notes (enfants, taf, hobbies…)", text: $contact.notes, axis: .vertical).lineLimit(3...12)
            }
            .navigationTitle(contact.name).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } } }
        }
    }
}

struct ContactEditor: View {
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""; @State private var cadence = 30
    @State private var hasBirthday = false; @State private var birthday = Date()
    @State private var gifts = ""; @State private var notes = ""
    var body: some View {
        NavigationStack {
            Form {
                TextField("Nom", text: $name)
                Stepper("Garder contact tous les \(cadence) j", value: $cadence, in: 7...365, step: 7)
                Toggle("Anniversaire", isOn: $hasBirthday)
                if hasBirthday { DatePicker("Date", selection: $birthday, displayedComponents: .date) }
                TextField("Idées cadeaux", text: $gifts, axis: .vertical).lineLimit(1...3)
                TextField("Notes (enfants, taf, hobbies…)", text: $notes, axis: .vertical).lineLimit(2...5)
            }
            .navigationTitle("Nouveau contact").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Ajouter") { ctx.insert(Contact(name: name, cadenceDays: cadence, birthday: hasBirthday ? birthday : nil, giftIdeas: gifts, notes: notes)); dismiss() }.disabled(name.isEmpty) }
            }
        }
    }
}

// MARK: - Anniversaires

struct BirthdaysView: View {
    @Query private var contacts: [Contact]
    @AppStorage(AppStorageKeys.birthdayRemindersOn) private var remindersOn = false
    private var withBirthday: [Contact] {
        contacts.filter { $0.birthday != nil }.sorted { daysUntil($0.birthday!) < daysUntil($1.birthday!) }
    }
    var body: some View {
        ZStack {
            Theme.background
            ScrollView {
                VStack(spacing: 12) {
                    if withBirthday.isEmpty {
                        EmptyState(icon: "gift", title: "Aucun anniversaire", message: "Ajoute les dates de naissance dans le CRM.")
                    } else {
                        reminderCard
                        ForEach(withBirthday) { c in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Image(systemName: "gift.fill").foregroundStyle(.socialTint)
                                    Text(c.name).font(.headline).foregroundStyle(Theme.textPrimary)
                                    Spacer()
                                    let d = daysUntil(c.birthday!)
                                    Text(d == 0 ? "Aujourd'hui" : "Dans \(d) j").font(.subheadline.bold()).foregroundStyle(d <= 7 ? Theme.warning : .socialTint)
                                }
                                Text(c.birthday!, format: .dateTime.day().month(.wide)).font(.caption).foregroundStyle(Theme.textSecondary)
                                if !c.giftIdeas.isEmpty { Label(c.giftIdeas, systemImage: "lightbulb.fill").font(.caption).foregroundStyle(.socialTint) }
                            }.frame(maxWidth: .infinity, alignment: .leading).card()
                        }
                    }
                }.padding(Theme.pad)
            }
        }
        .navigationTitle("Anniversaires").navigationBarTitleDisplayMode(.inline)
        .onAppear { if remindersOn { reschedule() } }
    }

    private var reminderCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: $remindersOn) {
                Label("Me rappeler les anniversaires", systemImage: "bell.badge.fill")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.textPrimary)
            }
            .tint(.socialTint)
            .onChange(of: remindersOn) { _, on in
                Task {
                    if on { _ = await NotificationManager.shared.requestAuthorization() }
                    reschedule()
                }
            }
            Text("Notification 3 jours avant, à 10 h, avec tes idées cadeaux.")
                .font(.caption2).foregroundStyle(Theme.textSecondary)
        }.card()
    }

    // Formule dans ReminderIDs: la suppression d'un contact (CRM) doit
    // retrouver le meme identifiant pour annuler le rappel.
    private func bdayID(_ c: Contact) -> String { ReminderIDs.birthday(name: c.name, birthday: c.birthday) }
    private func reschedule() {
        for c in withBirthday { NotificationManager.shared.cancel(id: bdayID(c)) }
        guard remindersOn else { return }
        let cal = Calendar.current
        for c in withBirthday {
            guard let bday = c.birthday else { continue }
            let (m, d) = BirthdayMath.reminderMonthDay(birthday: bday, daysBefore: 3, calendar: cal)
            let body = c.giftIdeas.isEmpty ? "Pense à lui souhaiter" : "Idées : \(c.giftIdeas)"
            NotificationManager.shared.scheduleYearly(
                id: bdayID(c),
                title: "Anniversaire de \(c.name) dans 3 jours",
                body: body, month: m, day: d, hour: 10, minute: 0)
        }
    }

    private func daysUntil(_ birthday: Date) -> Int {
        let cal = Calendar.current
        let now = cal.startOfDay(for: .now)
        var comps = cal.dateComponents([.month, .day], from: birthday)
        comps.year = cal.component(.year, from: now)
        var next = cal.date(from: comps) ?? now
        if next < now { comps.year! += 1; next = cal.date(from: comps) ?? now }
        return cal.dateComponents([.day], from: now, to: next).day ?? 0
    }
}

/// Jour du rappel annuel d'anniversaire.
enum BirthdayMath {
    /// Le decalage etait calcule sur l'ANNEE DE NAISSANCE: ne le 2 mars 2000
    /// (bissextile), le rappel tombait le 28 fevrier, soit 2 jours avant les
    /// annees normales alors que le texte dit "dans 3 jours". Le calcul se
    /// fait maintenant sur une annee non bissextile (3 annees sur 4 justes;
    /// les annees bissextiles, le rappel arrive un jour plus tot, jamais en
    /// retard). Un 29 fevrier est fete le 1er mars les annees normales.
    static func reminderMonthDay(birthday: Date, daysBefore: Int, calendar: Calendar = .current) -> (month: Int, day: Int) {
        var comps = calendar.dateComponents([.month, .day], from: birthday)
        comps.year = 2001   // annee non bissextile de reference
        let anchor = calendar.date(from: comps) ?? birthday
        let remind = calendar.date(byAdding: .day, value: -daysBefore, to: anchor) ?? anchor
        return (calendar.component(.month, from: remind), calendar.component(.day, from: remind))
    }
}

// MARK: - Events

struct EventsView: View {
    @Environment(\.modelContext) private var ctx
    @Query(sort: \SocialEvent.date) private var events: [SocialEvent]
    @State private var showAdd = false
    private var upcoming: [SocialEvent] { events.filter { $0.date >= Calendar.current.startOfDay(for: .now) } }
    var body: some View {
        ZStack {
            Theme.background
            ScrollView {
                VStack(spacing: 12) {
                    if upcoming.isEmpty {
                        EmptyState(icon: "calendar.badge.plus", title: "Aucun event", message: "Organise une sortie, un dîner, un week-end.")
                    } else {
                        ForEach(upcoming) { e in
                            HStack {
                                VStack {
                                    Text(e.date, format: .dateTime.day()).font(.title2.bold()).foregroundStyle(.socialTint)
                                    Text(e.date, format: .dateTime.month(.abbreviated)).font(.caption2).foregroundStyle(Theme.textSecondary)
                                }.frame(width: 50)
                                VStack(alignment: .leading) {
                                    Text(e.title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.textPrimary)
                                    if !e.location.isEmpty { Label(e.location, systemImage: "mappin").font(.caption).foregroundStyle(Theme.textSecondary) }
                                    Text(e.date, style: .time).font(.caption).foregroundStyle(Theme.textSecondary)
                                }
                                Spacer()
                            }.card(padding: 12)
                                .contextMenu { Button(role: .destructive) { NotificationManager.shared.cancel(id: ReminderIDs.socialEvent(title: e.title, date: e.date)); ctx.delete(e) } label: { Label("Supprimer", systemImage: "trash") } }
                        }
                    }
                }.padding(Theme.pad)
            }
        }
        .navigationTitle("Sorties & events").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button { showAdd = true } label: { Image(systemName: "plus") }.accessibilityLabel("Ajouter") } }
        .sheet(isPresented: $showAdd) { EventEditor() }
    }
}

struct EventEditor: View {
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""; @State private var date = Date(); @State private var location = ""; @State private var remind = true
    var body: some View {
        NavigationStack {
            Form {
                TextField("Titre", text: $title)
                DatePicker("Quand", selection: $date)
                TextField("Lieu", text: $location)
                Toggle("Me rappeler la veille", isOn: $remind)
            }
            .navigationTitle("Nouvel event").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Ajouter") {
                    ctx.insert(SocialEvent(title: title, date: date, location: location))
                    if remind { NotificationManager.shared.schedule(id: ReminderIDs.socialEvent(title: title, date: date), title: "Demain : \(title)", body: location.isEmpty ? "" : "\(location)", at: Calendar.current.date(byAdding: .day, value: -1, to: date) ?? date) }
                    dismiss()
                }.disabled(title.isEmpty) }
            }
        }
    }
}

// MARK: - Import Contacts

struct ContactImportSheet: View {
    let existingNames: Set<String>
    let onImport: ([Contact]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var phoneContacts: [CNContact] = []
    @State private var selected: Set<String> = []
    @State private var loading = true
    @State private var denied = false

    var body: some View {
        NavigationStack {
            Group {
                if loading {
                    ProgressView("Chargement des contacts…").frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if denied {
                    ContentUnavailableView("Accès refusé", systemImage: "person.crop.circle.badge.xmark",
                        description: Text("Autorise l'accès aux Contacts dans Réglages > Re:solve."))
                } else if phoneContacts.isEmpty {
                    ContentUnavailableView("Aucun contact", systemImage: "person.2", description: Text("Ton carnet d'adresses est vide."))
                } else {
                    List(phoneContacts, id: \.identifier) { c in
                        let name = [c.givenName, c.familyName].filter { !$0.isEmpty }.joined(separator: " ")
                        let already = existingNames.contains(name)
                        HStack {
                            VStack(alignment: .leading) {
                                Text(name.isEmpty ? "(Sans nom)" : name).font(.subheadline.weight(.semibold))
                                if let bday = c.birthday?.date {
                                    Text(bday, format: .dateTime.day().month(.wide)).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if already {
                                Text("Déjà importé").font(.caption2).foregroundStyle(.secondary)
                            } else if selected.contains(c.identifier) {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(.socialTint)
                            } else {
                                Image(systemName: "circle").foregroundStyle(.secondary)
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            guard !already else { return }
                            if selected.contains(c.identifier) { selected.remove(c.identifier) }
                            else { selected.insert(c.identifier) }
                        }
                        .foregroundStyle(already ? .secondary : .primary)
                    }
                }
            }
            .navigationTitle("Importer des contacts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Importer (\(selected.count))") {
                        let toImport = phoneContacts.filter { selected.contains($0.identifier) }.map { c -> Contact in
                            let name = [c.givenName, c.familyName].filter { !$0.isEmpty }.joined(separator: " ")
                            let bday = c.birthday?.date
                            return Contact(name: name.isEmpty ? "(Sans nom)" : name, cadenceDays: 30, birthday: bday, giftIdeas: "", notes: "")
                        }
                        onImport(toImport)
                        dismiss()
                    }
                    .disabled(selected.isEmpty)
                }
            }
        }
        .task { await fetchContacts() }
    }

    private func fetchContacts() async {
        let store = CNContactStore()
        let granted = await withCheckedContinuation { cont in
            store.requestAccess(for: .contacts) { ok, _ in cont.resume(returning: ok) }
        }
        guard granted else {
            await MainActor.run { denied = true; loading = false }
            return
        }
        let keys: [CNKeyDescriptor] = [
            CNContactGivenNameKey as CNKeyDescriptor,
            CNContactFamilyNameKey as CNKeyDescriptor,
            CNContactBirthdayKey as CNKeyDescriptor,
        ]
        let request = CNContactFetchRequest(keysToFetch: keys)
        do {
            var fetched: [CNContact] = []
            try store.enumerateContacts(with: request) { c, _ in fetched.append(c) }
            await MainActor.run {
                phoneContacts = fetched
                    .filter { !($0.givenName + $0.familyName).trimmingCharacters(in: .whitespaces).isEmpty }
                    .sorted { ($0.familyName + $0.givenName) < ($1.familyName + $1.givenName) }
                loading = false
            }
        } catch {
            await MainActor.run { loading = false }
        }
    }
}
