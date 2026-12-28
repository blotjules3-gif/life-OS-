import SwiftUI
import PhotosUI

// MARK: - Produit absent des bases : photos de l'emballage, lecture par l'IA, note

/// Photos de l'app vers `PackageReader`, avec l'IA disponible sur cet appareil.
enum PackagePhotos {
    enum Engine: Equatable {
        case apple, key(String), textOnly
    }

    @MainActor static var engine: Engine {
        if AppleIntelligenceProvider().availability.isAvailable { return .apple }
        return FoodPhotoAnalyzer.providerName.map(Engine.key) ?? .textOnly
    }

    /// Redresse et lit le texte, hors de l'ecran.
    static func prepare(_ img: UIImage, barcode: String) async -> PackagePhoto? {
        let languages = WorldLabels.ocrLanguages(barcode: barcode)
        return await Task.detached(priority: .userInitiated) { img.jpegData(compressionQuality: 0.9).flatMap { PackagePhoto(data: $0, languages: languages) } }.value
    }

    static func read(_ photos: [PackagePhoto]) async -> PackageReading {
        let hasKey = await FoodPhotoAnalyzer.isAvailable
        return await PackageReader.read(photos, remote: hasKey ? { photos, prompt in
            // Petits caracteres: 768 px (repas) ne suffisent pas.
            guard case .success(let r) = await FoodPhotoAnalyzer.ask(prompt, images: photos.map { UIImage(cgImage: $0.image) }, maxSide: 1600) else { return nil }
            return r
        } : nil)
    }

    static func read(_ images: [UIImage], barcode: String) async -> (reading: PackageReading, text: String) {
        var photos: [PackagePhoto] = []
        for i in images { if let p = await prepare(i, barcode: barcode) { photos.append(p) } }
        return (await read(photos), photos.map(\.text).joined(separator: "\n"))
    }
}

/// Ce que l'ecran affiche et ce que l'utilisateur corrige. Une nouvelle lecture remplace
/// seulement ce que la lecture d'avant avait ecrit, jamais une correction.
struct PackageDraft: Equatable {
    var name = "", brand = "", ingredients = ""
    var kind: PackageReading.Kind = .food
    var nutrition = NutritionDraft()
    private(set) var engine: String?
    var genericName: String?
    private var auto = PackageReading()
    private var autoNutrition = NutritionDraft()

    mutating func apply(_ r: PackageReading) {
        func fill(_ field: inout String, _ old: String?, _ new: String?) {
            if let new, field.isEmpty || field == old { field = new }
        }
        fill(&name, auto.name, r.name)
        fill(&brand, auto.brand, r.brand)
        fill(&ingredients, auto.ingredients, r.ingredients)
        if let k = r.kind, kind == (auto.kind ?? .food) { kind = k }
        if let n = r.nutriments {
            if nutrition == autoNutrition { nutrition = NutritionDraft() }
            nutrition.apply(n)
            autoNutrition = nutrition
        }
        auto = r
        engine = r.engine
    }

    var isEmpty: Bool { [name, ingredients].allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } && nutrition.isEmpty }

    func product(barcode: String, now: Date = Date()) -> CatalogProduct {
        func trim(_ s: String) -> String? {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : t
        }
        var p = CatalogProduct(barcode: barcode, source: .local, name: trim(name) ?? "Produit \(barcode.suffix(4))")
        p.brand = trim(brand)
        p.categories = kind.tags
        p.genericName = genericName
        if let list = trim(ingredients) { p.setPhotographedIngredients(list) }
        if kind.hasNutrition { p.nutriments = nutrition.nutriments }
        let by = engine.map { "lue par \($0)" } ?? (auto.isEmpty ? "tapée par toi" : "lue sur tes photos")
        p.localNote = "Fiche \(by) le \(now.formatted(date: .abbreviated, time: .omitted)). Non vérifiée : compare avec le paquet."
        return p
    }
}

struct UnknownProductView: View {
    let barcode: String
    var trace: String = ""
    var onSaved: (CatalogProduct) -> Void
    @Environment(\.dismiss) private var dismiss

    static let maxPhotos = 4

    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var showCamera = false
    @State private var thumbs: [UIImage] = []
    @State private var photos: [PackagePhoto] = []
    @State private var reading = false
    @State private var draft = PackageDraft()
    @State private var engine: PackagePhotos.Engine = .textOnly
    @State private var error: String?
    /// Avant toute photo: ce que disent les autres produits du meme fabricant.
    @State private var guess: ProductEstimate?
    /// Recherche web avec la cle Gemini de l'utilisateur.
    @State private var web: WebState = .idle
    private enum WebState: Equatable { case idle, searching, found(String?), object(String), nothing, failed(String) }

    private var current: CatalogProduct {
        var p = draft.product(barcode: barcode)
        p.estimate = guess
        return p
    }

    private var cameraAvailable: Bool {
        #if targetEnvironment(macCatalyst)
        return false
        #else
        return UIImagePickerController.isSourceTypeAvailable(.camera)
        #endif
    }

    var body: some View {
        Form {
            photoSection
            if !draft.isEmpty || guess != nil { scoreSection }
            Section("Produit") {
                TextField("Nom", text: $draft.name)
                TextField("Marque", text: $draft.brand)
                Picker("Type", selection: $draft.kind) { ForEach(PackageReading.Kind.allCases) { Text($0.label).tag($0) } }
            }
            Section(draft.kind == .medicine ? "Excipients (« autres composants »)" : "Ingrédients") {
                TextEditor(text: $draft.ingredients).frame(minHeight: 90).accessibilityLabel("Ingrédients")
            }
            if draft.kind.hasNutrition {
                Section { NutritionDraftFields(draft: $draft.nutrition) } header: { Text("Valeurs pour 100 g (vide = inconnu)") }
            }
            if !trace.isEmpty { Section("Recherche faite") { Text("Code \(barcode). \(trace)").font(.caption).foregroundStyle(.secondary) } }
        }
        .navigationTitle("Produit inconnu").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("Enregistrer") { save() }.disabled(draft.isEmpty && guess == nil || reading) }
        }
        .onAppear { engine = PackagePhotos.engine }
        .task {
            guard guess == nil, let list = await ProductCatalog.neighbours(barcode: barcode) else { return }
            guess = ProductEstimate.maker(list, key: "maker:\(barcode.prefix(9))")
        }
        .task { await searchTheWeb() }
        .onChange(of: pickerItems) { _, items in
            guard !items.isEmpty else { return }
            Task {
                var images: [UIImage] = []
                for i in items { if let d = try? await i.loadTransferable(type: Data.self), let img = UIImage(data: d) { images.append(img) } }
                pickerItems = []
                if images.isEmpty { error = "Photo illisible." } else { await add(images) }
            }
        }
        #if !targetEnvironment(macCatalyst)
        .fullScreenCover(isPresented: $showCamera) {
            CameraPicker { img in showCamera = false; if let img { Task { await add([img]) } } }.ignoresSafeArea()
        }
        #endif
        #if DEBUG
        // `-yukoPackage a.jpg,b.jpg` : lit ces fichiers (le simulateur n'a pas de camera).
        .task {
            guard let list = DebugLaunchFlags.value("-yukoPackage"), photos.isEmpty else { return }
            await add(list.split(separator: ",").compactMap { UIImage(contentsOfFile: String($0)) })
        }
        #endif
    }

    private var photoSection: some View {
        Section {
            Text("Ce produit n'est dans aucune base. Photographie l'emballage : la face avant, la liste d'ingrédients et le tableau nutritionnel. Re:solve les lit et donne une note.")
                .font(.callout)
            if !thumbs.isEmpty {
                HStack(spacing: 8) {
                    ForEach(Array(thumbs.enumerated()), id: \.offset) { _, t in
                        Image(uiImage: t).resizable().scaledToFill().frame(width: 60, height: 60)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous)).accessibilityHidden(true)
                    }
                }
            }
            if reading {
                HStack { ProgressView(); Text("Lecture de l'emballage…").foregroundStyle(.secondary) }
            } else if thumbs.count < Self.maxPhotos {
                if cameraAvailable {
                    Button { showCamera = true } label: { Label(thumbs.isEmpty ? "Photographier l'emballage" : "Ajouter une photo", systemImage: "camera") }
                }
                PhotosPicker(selection: $pickerItems, maxSelectionCount: Self.maxPhotos - thumbs.count, matching: .images) {
                    Label("Choisir dans mes photos", systemImage: "photo.on.rectangle")
                }
            }
            switch web {
            case .idle: EmptyView()
            case .searching: HStack { ProgressView(); Text("Recherche sur le web, jusqu'à 40 secondes…").foregroundStyle(.secondary) }
            case .found(let site): Label("Trouvé sur \(site ?? "le web"). Vérifie avec le paquet.", systemImage: "globe").font(.subheadline)
            case .object(let name): Label("\(name) : c'est un objet, il n'y a rien à noter.", systemImage: "globe").font(.subheadline)
            case .nothing: Label("Rien de sûr trouvé sur le web pour ce code.", systemImage: "globe").font(.subheadline).foregroundStyle(.secondary)
            case .failed(let m): Label(m, systemImage: "globe").font(.subheadline).foregroundStyle(Theme.warning)
            }
            if let error { Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning).font(.subheadline) }
        } footer: {
            switch engine {
            case .apple: Text("Lu par Apple Intelligence, sur cet appareil. Rien n'est envoyé.")
            case .key(let name): Text("Lu par \(name), avec ta clé : les photos lui sont envoyées.")
            case .textOnly:
                VStack(alignment: .leading, spacing: 6) {
                    Text("Apple Intelligence n'est pas disponible ici : lecture de texte seule, à vérifier. Avec une clé dans les réglages de ton coach, la lecture est meilleure.")
                    NavigationLink("Réglages de ton coach") { CoachAIProviderView() }.font(.footnote)
                }
            }
        }
    }

    private var scoreSection: some View {
        let r = ProductScore.evaluate(current)
        return Section("Note") {
            if let v = r.value {
                HStack(alignment: .firstTextBaseline) {
                    Text("\(v)").font(.system(size: 40, weight: .bold).monospacedDigit()).foregroundStyle(scoreColor(v))
                    Text("/100").foregroundStyle(.secondary)
                    Spacer()
                    Text(r.estimated ? "Estimée" : r.provisional ? "Provisoire" : r.label ?? "").font(.subheadline)
                }
                .accessibilityElement(children: .combine)
            } else {
                Text("Pas encore de note exacte.").font(.headline)
            }
            if r.estimated, let guess, draft.isEmpty {
                Text("D'après \(guess.count) produits du même fabricant. Photographie l'emballage pour la vraie note.").font(.caption).foregroundStyle(.secondary)
            } else if !r.missing.isEmpty {
                Text("Manque : \(r.missing.joined(separator: ", ")). Ajoute une photo ou tape la valeur."
                     + (r.value == nil ? " Sinon, la note sera estimée d'après des produits semblables." : ""))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func searchTheWeb() async {
        guard web == .idle else { return }
        web = .searching
        switch await ProductServer.find(barcode) {
        case .found(let r) where r.isObject: web = .object(r.name ?? "Objet"); return
        case .found(let r):
            draft.genericName = r.category
            draft.apply(r.reading)
            web = .found(r.page)
            await estimateHoles()
            return
        case .nothing: web = .nothing
        case .unavailable(let m): web = .failed(m)
        }
        // Le serveur n'a rien ou n'a plus de recherches: la cle Gemini de l'utilisateur, s'il en a une.
        guard let key = AIProviderCredentials.shared.key(for: .gemini) else { return }
        web = .searching
        switch await WebProductSearch.find(barcode: barcode, key: key) {
        case .found(let r, let page):
            draft.apply(r)
            web = .found(page)
            await estimateHoles()
        case .nothing: web = .nothing
        case .unavailable(let m): web = .failed(m)
        }
    }

    /// Au Japon ou en Russie, l'etiquette ne donne ni graisses saturees ni sucres: les produits
    /// semblables remplissent ces trous, et la note est dite « estimée ».
    private func estimateHoles() async {
        let p = draft.product(barcode: barcode)
        if ProductScore.evaluate(p).value == nil, case .made(let e) = await ProductCompletion.estimate(p) { guess = e }
    }

    private func add(_ images: [UIImage]) async {
        reading = true; defer { reading = false }
        error = nil
        for img in images.prefix(Self.maxPhotos - thumbs.count) {
            guard let p = await PackagePhotos.prepare(img, barcode: barcode) else { error = "Photo illisible."; continue }
            photos.append(p)
            thumbs.append(img.preparingThumbnail(of: CGSize(width: 180, height: 180)) ?? img)
        }
        guard !photos.isEmpty else { return }
        let r = await PackagePhotos.read(photos)
        if r.isEmpty { error = "Rien de lisible sur \(photos.count > 1 ? "ces photos" : "cette photo"). Essaie de plus près, bien à plat et sans reflet." }
        draft.apply(r)
        await estimateHoles()
    }

    private func save() {
        if draft.kind.hasNutrition, let bad = draft.nutrition.problem { error = bad; return }
        let p = draft.product(barcode: barcode)
        if let guess { ProductStore.shared.saveEstimate(guess) }
        do { try ProductStore.shared.saveLocal(p) } catch { self.error = error.localizedDescription; return }
        Haptics.medium()
        onSaved(p)
        dismiss()
    }
}
