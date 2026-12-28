import SwiftUI
import SwiftData
import PhotosUI
@preconcurrency import Vision
import VisionKit
import UIKit

// MARK: - OCR on-device (Apple Vision, gratuit, hors-ligne)

enum DocOCR {
    static func recognize(_ image: UIImage) async -> String {
        await observations(image).map(\.text).joined(separator: "\n")
    }

    /// Pour un TABLEAU: une ligne de texte par ligne du tableau (voir `LabelOCR.rows`).
    static func recognizeRows(_ image: UIImage) async -> String { LabelOCR.rows(await observations(image)) }

    private static func observations(_ image: UIImage) async -> [(text: String, box: CGRect)] {
        guard let cg = image.cgImage else { return [] }
        return await withCheckedContinuation { cont in
            let request = VNRecognizeTextRequest { req, _ in
                cont.resume(returning: (req.results as? [VNRecognizedTextObservation] ?? []).compactMap { o in
                    o.topCandidates(1).first.map { ($0.string, o.boundingBox) }
                })
            }
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.recognitionLanguages = ["fr-FR", "en-US"]
            // Le cgImage n'a pas l'orientation de l'UIImage: sans elle, une photo
            // portrait de la phototheque (orientation .right) etait lue de travers.
            let handler = VNImageRequestHandler(cgImage: cg, orientation: cgOrientation(image.imageOrientation), options: [:])
            DispatchQueue.global(qos: .userInitiated).async { try? handler.perform([request]) }
        }
    }

    static func cgOrientation(_ o: UIImage.Orientation) -> CGImagePropertyOrientation {
        switch o {
        case .up: return .up
        case .down: return .down
        case .left: return .left
        case .right: return .right
        case .upMirrored: return .upMirrored
        case .downMirrored: return .downMirrored
        case .leftMirrored: return .leftMirrored
        case .rightMirrored: return .rightMirrored
        @unknown default: return .up
        }
    }
}

// MARK: - Classement par règles (texte → catégorie)

enum DocClassifier {
    /// Categorie trouvee par mot-cle, ou nil si aucun ne correspond. Avant,
    /// tout texte inconnu (OCR vide compris) devenait "Identité" et etait
    /// presente comme "Classé automatiquement": un classement invente.
    static func categorize(_ text: String) -> String? {
        let t = text.lowercased().folding(options: .diacriticInsensitive, locale: .current)
        func has(_ ks: String...) -> Bool { ks.contains { t.contains($0) } }
        if has("facture", "montant", " ttc", " tva", "total a payer", "invoice", "n° client") { return "Facture" }
        if has("ordonnance", "medecin", "mutuelle", "assurance maladie", "vaccin", "posologie") { return "Santé" }
        if has("impot", "avis d'imposition", "fiscal", "urssaf", "tax return") { return "Impôts" }
        if has("carte d'identite", "passeport", "passport", "permis de conduire", "titre de sejour") { return "Identité" }
        if has("garantie", "warranty", "ticket de caisse", "bon d'achat") { return "Garantie" }
        if has("contrat", "bail", "police d'assurance", "conditions generales", "signature des parties") { return "Contrat" }
        return nil
    }

    /// Categorie a ranger quand aucun mot-cle n'a ete reconnu.
    static let unknownCategory = "Autre"

    static func suggestedTitle(_ text: String, category: String) -> String {
        let lines = text.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.count >= 4 && $0.count <= 60 }
        return lines.first ?? (category.isEmpty ? "Document" : "Document \(category)")
    }
}

let docCategories = ["Identité", "Contrat", "Facture", "Garantie", "Santé", "Impôts", DocClassifier.unknownCategory]

// MARK: - Scan & classement

struct DocScanView: View {
    @Environment(\.modelContext) private var ctx
    @State private var image: UIImage?
    @State private var text = ""
    @State private var category = DocClassifier.unknownCategory
    /// Vrai seulement si un mot-cle a vraiment ete reconnu.
    @State private var autoClassified = false
    @State private var lastAutoCategory: String?
    @State private var title = ""
    @State private var busy = false
    @State private var analyzed = false
    @State private var pickerItem: PhotosPickerItem?
    @State private var showCamera = false
    @State private var showFilePicker = false
    /// Toutes les pages du scan en cours (la premiere sert de vignette).
    @State private var pages: [UIImage] = []
    @State private var savedToast = false
    @State private var saveError: String?
    @State private var showAddPhoto = false

    private var cameraAvailable: Bool { VNDocumentCameraViewController.isSupported }

    var body: some View {
        ZStack {
            Theme.background
            ScrollView {
                VStack(spacing: 16) {
                    preview
                    if pages.isEmpty { sourceButtons } else { pageStrip }
                    if busy { ProgressView("Lecture du texte…").padding() }
                    if let saveError {
                        // Etat d'erreur visible: sans lui, l'utilisateur croit
                        // son document range alors que l'image est perdue.
                        Label(saveError, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote).foregroundStyle(Theme.warning)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 4)
                    }
                    if analyzed { resultCard }
                }
                .padding()
            }
            // Toutes les pages d'un PDF depose, comme le bouton Fichier.
            .onDesktopPagesDrop(perform: { dropped in
                saveError = nil; handle(dropped)
            }, onFailure: {
                saveError = "Ce fichier n'a pas pu être lu comme image ou PDF."
            })
            if savedToast { toast }
        }
        .navigationTitle("Scan & classement").navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $showFilePicker, allowedContentTypes: [.image, .pdf]) { result in
            switch result {
            case .success(let url):
                // Toutes les pages : un PDF de cinq pages importe depuis le bureau
                // n'entrait dans l'app que par sa page 0, comme le scanner du telephone.
                let pages = DesktopImageHelper.loadPages(from: url)
                if pages.isEmpty { saveError = "Ce fichier n'a pas pu être lu comme image ou PDF." }
                else { saveError = nil; handle(pages) }
            case .failure(let error):
                saveError = "Import impossible : \(error.localizedDescription)"
            }
        }
        .sheet(isPresented: $showCamera) {
            DocumentScannerView { pages in if !pages.isEmpty { handle(pages) } }
                .ignoresSafeArea()
        }
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data) {
                    handle(img)
                } else {
                    saveError = "Cette photo n'a pas pu être chargée."
                }
                // Sinon choisir deux fois la meme photo ne declencherait rien.
                pickerItem = nil
            }
        }
    }

    private var preview: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
                    .frame(maxHeight: 240)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.radiusSmall))
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "doc.viewfinder.fill").font(.system(size: 46)).foregroundStyle(.adminTint)
                    #if targetEnvironment(macCatalyst)
                    Text("Glisse un document ici ou choisis un fichier").font(.headline).foregroundStyle(Theme.textPrimary)
                    Text("Supporte les images et les documents PDF").font(.caption).foregroundStyle(Theme.textSecondary)
                    #else
                    Text("Scanne ou choisis un document").font(.subheadline).foregroundStyle(Theme.textSecondary)
                    Text("Re:solve lit le texte, devine la catégorie et le range tout seul.")
                        .font(.caption).foregroundStyle(Theme.textSecondary).multilineTextAlignment(.center)
                    #endif
                }
                .frame(maxWidth: .infinity).padding(.vertical, 34)
                .raisedSurface(RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6])).foregroundStyle(Color.adminTint.opacity(0.35)))
            }
        }
    }

    private var sourceButtons: some View {
        HStack(spacing: 12) {
            #if targetEnvironment(macCatalyst)
            Button {
                showFilePicker = true
            } label: {
                Label("Fichiers (Finder)...", systemImage: "folder.fill").frame(maxWidth: .infinity)
            }
            .buttonStyle(LifeOSGlassButtonStyle(prominent: true)).tint(.adminTint)

            PhotosPicker(selection: $pickerItem, matching: .images) {
                Label("Photothèque", systemImage: "photo").frame(maxWidth: .infinity)
            }
            .buttonStyle(LifeOSGlassButtonStyle()).tint(.adminTint)
            #else
            if cameraAvailable {
                Button { showCamera = true } label: {
                    Label("Scanner", systemImage: "camera.fill").frame(maxWidth: .infinity)
                }.buttonStyle(LifeOSGlassButtonStyle(prominent: true)).tint(.adminTint)
            }
            PhotosPicker(selection: $pickerItem, matching: .images) {
                Label("Choisir une photo", systemImage: "photo").frame(maxWidth: .infinity)
            }
            .buttonStyle(LifeOSGlassButtonStyle()).tint(.adminTint)
            #endif
        }
    }

    private var resultCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                if autoClassified {
                    Image(systemName: "infinity").foregroundStyle(.adminTint)
                    Text("Classé automatiquement").font(.subheadline.weight(.semibold))
                } else {
                    // Pas de faux "classé": on dit qu'il faut choisir.
                    Image(systemName: "questionmark.folder").foregroundStyle(Theme.warning)
                    Text(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                         ? "Aucun texte lu : choisis la catégorie"
                         : "Catégorie non reconnue : choisis-la")
                        .font(.subheadline.weight(.semibold))
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Catégorie").font(.caption).foregroundStyle(Theme.textSecondary)
                Picker("Catégorie", selection: $category) {
                    ForEach(docCategories, id: \.self) { Text($0).tag($0) }
                }.pickerStyle(.menu).tint(.adminTint)
                // Un choix a la main n'est plus "automatique".
                .onChange(of: category) { _, new in autoClassified = lastAutoCategory != nil && new == lastAutoCategory }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Titre").font(.caption).foregroundStyle(Theme.textSecondary)
                TextField("Titre du document", text: $title).textFieldStyle(.roundedBorder)
            }
            if !text.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Texte reconnu").font(.caption).foregroundStyle(Theme.textSecondary)
                    Text(text).font(.caption).foregroundStyle(Theme.textPrimary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .raisedSurface(RoundedRectangle(cornerRadius: 10), .nested)
                        .lineLimit(8)
                }
            }
            Button { save() } label: {
                Label("Ranger dans le coffre-fort", systemImage: "lock.doc.fill").frame(maxWidth: .infinity)
            }.buttonStyle(LifeOSGlassButtonStyle(prominent: true)).tint(.adminTint)
            .disabled(busy)
        }
        .padding()
        .raisedSurface(RoundedRectangle(cornerRadius: 16))
    }

    private var toast: some View {
        VStack {
            Spacer()
            Label("Rangé dans le coffre-fort", systemImage: "checkmark.circle.fill")
                .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                .padding(.horizontal, 18).padding(.vertical, 12)
                .background(Theme.success, in: Capsule())
                .padding(.bottom, 30)
        }
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private func handle(_ img: UIImage) { handle([img]) }

    /// Traite TOUTES les pages. Le texte reconnu est celui de l'ensemble du document,
    /// donc une date d'expiration ou un montant en derniere page est enfin trouve.
    private func handle(_ incoming: [UIImage]) {
        guard !incoming.isEmpty else { return }
        // Un document en cours s'enrichit: une nouvelle capture AJOUTE des pages,
        // elle n'efface jamais celles deja prises.
        let wasEmpty = pages.isEmpty
        pages += incoming
        // Un titre deja la (peut etre tape a la main) survit a l'ajout d'une page.
        reanalyze(keepTitle: !wasEmpty)
    }

    // MARK: - Pages avant rangement: ordre, rotation, retrait, ajout

    private var pageStrip: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("\(pages.count) page\(pages.count > 1 ? "s" : "")")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.textPrimary)
                Spacer()
                Menu {
                    if cameraAvailable {
                        Button { showCamera = true } label: {
                            Label("Scanner", systemImage: "camera.fill")
                        }
                    }
                    Button { showAddPhoto = true } label: {
                        Label("Photo", systemImage: "photo")
                    }
                    Button { showFilePicker = true } label: {
                        Label("Fichier", systemImage: "folder")
                    }
                    Divider()
                    Button(role: .destructive) { reset() } label: {
                        Label("Recommencer", systemImage: "arrow.counterclockwise")
                    }
                } label: { Label("Ajouter des pages", systemImage: "plus") }
                .font(.subheadline.weight(.semibold))
                .disabled(busy)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(Array(pages.enumerated()), id: \.offset) { i, pg in
                        VStack(spacing: 6) {
                            Image(uiImage: pg).resizable().scaledToFit()
                                .frame(width: 84, height: 110)
                                .background(Color.white)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .overlay(alignment: .topLeading) {
                                    Text("\(i + 1)").font(.caption2.bold()).padding(4)
                                        .glassControl(Capsule()).padding(4)
                                }
                            HStack(spacing: 8) {
                                pageButton("chevron.left", "Déplacer à gauche", disabled: i == 0) { move(i, by: -1) }
                                pageButton("rotate.right", "Tourner") { rotate(i) }
                                pageButton("chevron.right", "Déplacer à droite", disabled: i == pages.count - 1) { move(i, by: 1) }
                                pageButton("trash", "Retirer la page") { remove(i) }
                            }
                        }
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .padding(12)
        .raisedSurface(RoundedRectangle(cornerRadius: 16))
        .photosPicker(isPresented: $showAddPhoto, selection: $pickerItem, matching: .images)
    }

    private func pageButton(_ icon: String, _ label: String, disabled: Bool = false,
                            _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.caption.weight(.semibold)).frame(width: 18, height: 18)
        }
        .buttonStyle(.plain)
        .foregroundStyle(disabled ? Theme.textSecondary.opacity(0.4) : Theme.textPrimary)
        .disabled(disabled || busy)
        .accessibilityLabel(label)
    }

    private func move(_ i: Int, by delta: Int) {
        let j = i + delta
        guard pages.indices.contains(i), pages.indices.contains(j) else { return }
        pages.swapAt(i, j)
        reanalyze(keepTitle: true)
    }

    private func rotate(_ i: Int) {
        guard pages.indices.contains(i) else { return }
        pages[i] = pages[i].rotatedClockwise()
        reanalyze(keepTitle: true)
    }

    private func remove(_ i: Int) {
        guard pages.indices.contains(i) else { return }
        pages.remove(at: i)
        if pages.isEmpty { image = nil; text = ""; analyzed = false; return }
        reanalyze(keepTitle: true)
    }

    /// Relit le texte de toutes les pages, dans leur ordre actuel: une page
    /// tournee ou deplacee change ce que l'OCR lit et l'ordre du texte.
    private func reanalyze(keepTitle: Bool) {
        let current = pages
        image = current.first
        analyzed = false; busy = true
        Task {
            var parts: [String] = []
            for page in current { parts.append(await DocOCR.recognize(page)) }
            let recognized = parts.joined(separator: "\n\n")
            await MainActor.run {
                text = recognized
                if !keepTitle || title.isEmpty {
                    let found = DocClassifier.categorize(recognized)
                    lastAutoCategory = found
                    autoClassified = found != nil
                    category = found ?? DocClassifier.unknownCategory
                    title = DocClassifier.suggestedTitle(recognized, category: found ?? "")
                }
                busy = false; analyzed = true
            }
        }
    }

    private func save() {
        saveError = nil
        var filename: String? = nil
        var pageFiles: [String] = []
        let toSave = pages.isEmpty ? [image].compactMap { $0 } : pages
        for page in toSave {
            guard let data = page.jpegData(compressionQuality: 0.8),
                  let f = ImageStore.save(data, prefix: "doc") else { continue }
            pageFiles.append(f)
        }
        filename = pageFiles.first
        let pagesLost = pageFiles.count < toSave.count
        if pagesLost {
            // On n'enregistre PAS un document ampute en affichant "enregistré".
            // L'ecran garde ses pages pour permettre un nouvel essai : un faux succes
            // ferait croire l'archivage fait alors que des pages manquent.
            saveError = "Enregistrement interrompu : \(pageFiles.count) page(s) sur \(toSave.count) écrites. Rien n'a été archivé, réessaie."
            for f in pageFiles { ImageStore.delete(f) }   // pas de fichiers orphelins
            return
        }

        let doc = DocVault(title: title.isEmpty ? "Document" : title,
                           category: category, filename: filename, note: text,
                           pageFilenames: pageFiles)
        ctx.insert(doc)
        // "Range" seulement si la base l'a vraiment ecrit. Avant, le succes
        // s'affichait et la saisie s'effacait apres un simple insert.
        do {
            try ctx.save()
        } catch {
            ctx.delete(doc)
            for f in pageFiles { ImageStore.delete(f) }
            saveError = "Le document n'a pas pu être rangé. Tes pages sont conservées, réessaie."
            return
        }
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        withAnimation { savedToast = true }
        // reset : `pages` DOIT etre vide ici, sinon le scan suivant repart avec les
        // pages du precedent et enregistre un document melange.
        reset()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { withAnimation { savedToast = false } }
    }

    private func reset() {
        image = nil; pages = []; text = ""; analyzed = false; title = ""; pickerItem = nil; saveError = nil
        category = DocClassifier.unknownCategory; autoClassified = false; lastAutoCategory = nil
    }
}

// MARK: - Scanner de documents natif (VisionKit, sur appareil)

struct DocumentScannerView: UIViewControllerRepresentable {
    /// Rend TOUTES les pages. La version precedente ne lisait que la page 0 et jetait
    /// le reste en silence.
    var onScan: ([UIImage]) -> Void
    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let vc = VNDocumentCameraViewController()
        vc.delegate = context.coordinator
        return vc
    }
    func updateUIViewController(_ vc: VNDocumentCameraViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(onScan: onScan) }

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let onScan: ([UIImage]) -> Void
        init(onScan: @escaping ([UIImage]) -> Void) { self.onScan = onScan }
        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            let pages = (0..<scan.pageCount).map { scan.imageOfPage(at: $0) }
            controller.dismiss(animated: true) { self.onScan(pages) }
        }
        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
            controller.dismiss(animated: true) { self.onScan([]) }
        }
        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) {
            controller.dismiss(animated: true) { self.onScan([]) }
        }
    }
}
