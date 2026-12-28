import SwiftUI

// MARK: - Photo d'un produit ou d'un fruit -> la fiche, ou les produits possibles

struct PhotoSearchView: View {
    let image: UIImage
    /// Produit choisi (ou trouve sans doute possible) : l'ecran parent l'ouvre.
    var onCode: (String) -> Void
    var onProduce: (CatalogProduct) -> Void
    var onScan: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var finding: PhotoFinding?
    @State private var query = ""
    @State private var searching = false
    /// Photos et notes des propositions, chargees l'une apres l'autre.
    @State private var details: [String: CatalogProduct] = [:]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Image(uiImage: image).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: 220)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous)).accessibilityLabel("Ta photo")
                if let finding { answer(finding) } else {
                    HStack(spacing: 10) { ProgressView(); Text("Reconnaissance du produit…").foregroundStyle(.secondary) }
                        .frame(maxWidth: .infinity).padding(.vertical, 20)
                }
            }
            .padding(Theme.pad)
        }
        .background(Theme.background)
        .navigationTitle("Photo du produit").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer") { dismiss() } } }
        .task {
            guard finding == nil else { return }
            let f = await PhotoFinder.find(image)
            guard !Task.isCancelled else { return }
            query = f.name ?? ""
            finding = f
            switch f.kind {
            case .code(let c): Haptics.medium(); onCode(c)
            case .produce(let p) where f.sure: Haptics.medium(); onProduce(p)
            case .products(let hits):
                if f.sure, let h = hits.first { Haptics.medium(); onCode(h.code) } else { await load(hits) }
            default: break
            }
        }
    }

    @ViewBuilder private func answer(_ f: PhotoFinding) -> some View {
        switch f.kind {
        case .code, .products([]): EmptyView()
        case .produce(let p):
            Text("C'est bien ça ?").font(.headline)
            Button { onProduce(p) } label: { ProductRow(product: p) }.buttonStyle(.plain)
        case .products(let hits):
            VStack(alignment: .leading, spacing: 4) {
                Text("Lequel est-ce ?").font(.headline)
                Text("Plusieurs produits se ressemblent. Touche le tien.").font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(hits) { h in
                Button { onCode(h.code) } label: { row(h) }.buttonStyle(.plain)
            }
        case .nothing(let why):
            Label(why, systemImage: "questionmark.circle").font(.callout)
        }
        if case .code = f.kind { EmptyView() } else { correction }
    }

    private func row(_ h: ShopCatalog.Hit) -> some View {
        Group {
            if let p = details[h.code] { ProductRow(product: p) } else {
                HStack(spacing: 12) {
                    ProgressView().frame(width: 56, height: 56)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(h.name).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.textPrimary).lineLimit(2)
                        if let b = h.brand { Text(b).font(.caption).foregroundStyle(.secondary) }
                    }
                    Spacer(minLength: 6)
                }
                .padding(10).raisedSurface(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
        .contentShape(Rectangle())
    }

    private var correction: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Ce n'est pas le bon ?").font(.headline)
            HStack(spacing: 8) {
                TextField("Marque et nom du produit", text: $query).autocorrectionDisabled().submitLabel(.search).onSubmit { again() }
                    .padding(12).raisedSurface(RoundedRectangle(cornerRadius: 12, style: .continuous), .nested)
                Button { again() } label: { if searching { ProgressView() } else { Text("Chercher") } }
                    .buttonStyle(LifeOSGlassButtonStyle()).disabled(searching || query.trimmingCharacters(in: .whitespaces).count < 2)
            }
            Button { onScan() } label: { Label("Scanner son code-barres", systemImage: "barcode.viewfinder").frame(maxWidth: .infinity) }
                .buttonStyle(LifeOSGlassButtonStyle())
            Text("Le texte est d'abord lu sur ton iPhone. S'il ne suffit pas, la photo part vers le serveur de Re:solve, qui la reconnaît puis l'oublie.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.top, 6)
    }

    private func again() {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count >= 2, !searching else { return }
        searching = true
        Task {
            if let i = RawProduce.find(q), let p = RawProduce.product(i) { finding = .init(kind: .produce(p), name: q); searching = false; return }
            guard let hits = await PhotoFinder.search(q) else { finding = .init(kind: .nothing("La recherche n'a pas répondu. Vérifie ta connexion et réessaie."), name: q); searching = false; return }
            finding = hits.isEmpty ? .init(kind: .nothing("Rien trouvé pour « \(q) ». Scanne le code-barres, c'est plus sûr."), name: q) : .init(kind: .products(hits), name: q)
            searching = false
            await load(hits)
        }
    }

    private func load(_ hits: [ShopCatalog.Hit]) async {
        await withTaskGroup(of: (String, CatalogProduct?).self) { g in
            for h in hits where details[h.code] == nil {
                g.addTask {
                    // Le catalogue d'abord: gratuit et sans limite, il ne prend pas la place d'un scan.
                    if let p = await ShopCatalog.product(h.code) { return (h.code, p) }
                    if let p = ProductCache.get(barcode: h.code) ?? CosmeticIndex.current.product(barcode: h.code) ?? WorldFood.current.product(barcode: h.code) { return (h.code, p) }
                    return (h.code, await ProductCatalog.indexProducts(codes: [h.code])?[h.code])
                }
            }
            for await (code, p) in g {
                details[code] = p ?? {
                    let h = hits.first { $0.code == code }
                    var q = CatalogProduct(barcode: code, source: .food, name: h?.name ?? code); q.brand = h?.brand; q.isSummary = true
                    return q
                }()
            }
        }
    }
}
