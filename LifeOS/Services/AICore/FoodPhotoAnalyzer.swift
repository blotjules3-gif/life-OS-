import Foundation
import UIKit

/// Analyse une photo de plat avec un VRAI modèle de vision.
///
/// Avant, `FoodVision` classait l'image sur l'appareil puis lisait une table
/// de correspondance : « pizza » valait toujours 285 kcal, quelle que soit la
/// part. Ça ne regardait pas l'assiette, ça reconnaissait un mot.
///
/// Pourquoi ce fichier est autonome plutôt qu'un ajout dans `AIProvider` :
/// l'envoi d'une image change la forme du corps de requête (le `content`
/// devient un tableau de blocs au lieu d'une chaîne). Le faire dans le
/// protocole obligeait à toucher les huit providers, dont ceux du chat coach
/// qui marchent. Ici le rayon d'action est une seule fonctionnalité.
///
/// La clé vient du même trousseau que le chat : rien à configurer en plus.
enum FoodPhotoAnalyzer {

    struct Analysis {
        /// Un element par aliment visible (plus un nom de plat global: "soupe"
        /// pour une assiette de legumes ne se corrigeait pas).
        struct Item: Equatable {
            let name: String
            let grams: Double
            let preparation: String?
            let confidence: Double
            let alternatives: [String]
            /// Valeurs du modele pour la portion, utilisees seulement si Ciqual ne
            /// connait pas l'aliment.
            let kcal: Double
            let protein: Double
            let carbs: Double
            let fat: Double
        }
        let items: [Item]
        /// Question courte quand un detail change beaucoup les calories.
        let question: String?
        /// Ce que le modèle dit avoir vu, montré à l'utilisateur pour qu'il
        /// puisse juger si l'estimation est crédible.
        let note: String

        var name: String { items.map(\.name).joined(separator: ", ") }
    }

    enum Failure: Error {
        case noVisionKey        // aucune clé d'un provider qui sait voir
        case network(String)
        case unreadable(String) // réponse reçue mais pas exploitable
    }

    // MARK: - Providers capables de voir

    /// Uniquement des modèles dont le support image est certain. Groq et
    /// DeepSeek sont volontairement absents : leurs modèles par défaut dans
    /// cette app sont du texte seul, et proposer une analyse qui échoue est
    /// pire que ne pas la proposer.
    private struct VisionRoute {
        let slot: AIProviderCredentials.Slot
        let model: String
        let family: Family
        enum Family { case openAICompatible(url: String), anthropic }
    }

    private static let routes: [VisionRoute] = [
        .init(slot: .openai, model: "gpt-4o-mini",
              family: .openAICompatible(url: "https://api.openai.com/v1/chat/completions")),
        .init(slot: .gemini, model: "gemini-3.8-flash",
              family: .openAICompatible(url: "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions")),
        .init(slot: .openrouter, model: "openai/gpt-4o-mini",
              family: .openAICompatible(url: "https://openrouter.ai/api/v1/chat/completions")),
        .init(slot: .xai, model: "grok-2-vision-1212",
              family: .openAICompatible(url: "https://api.x.ai/v1/chat/completions")),
        .init(slot: .anthropic, model: "claude-haiku-4-5-20251001", family: .anthropic),
    ]

    /// Vrai si au moins une clé permet de voir. Sert à n'afficher le bouton
    /// « analyse IA » que quand il peut marcher.
    @MainActor
    static var isAvailable: Bool {
        routes.contains { AIProviderCredentials.shared.hasKey(for: $0.slot) }
    }

    @MainActor
    static var providerName: String? {
        routes.first { AIProviderCredentials.shared.hasKey(for: $0.slot) }?.slot.displayName
    }

    // MARK: - Analyse

    static func analyze(_ image: UIImage) async -> Result<Analysis, Failure> {
        switch await ask(prompt, images: [image]) {
        case .failure(let f): return .failure(f)
        case .success(let r):
            guard let a = parse(r.text) else { return .failure(.unreadable(String(r.text.prefix(120)))) }
            return .success(a)
        }
    }

    /// Une question sur des photos, au premier fournisseur configure qui sait voir. Sert au
    /// repas (768 px suffisent) et aux emballages (petits caracteres: `maxSide` plus grand).
    static func ask(_ prompt: String, images: [UIImage], maxSide: CGFloat = 768) async -> Result<(text: String, engine: String), Failure> {
        let picked: (VisionRoute, String)? = await MainActor.run {
            for r in routes {
                if let k = AIProviderCredentials.shared.key(for: r.slot) { return (r, k) }
            }
            return nil
        }
        guard let (route, apiKey) = picked else { return .failure(.noVisionKey) }
        let b64 = images.compactMap { jpegBase64($0, maxSide: maxSide) }
        guard !b64.isEmpty else { return .failure(.unreadable("photo illisible")) }

        let req: URLRequest
        switch route.family {
        case .openAICompatible(let url):
            req = openAIRequest(url: url, model: route.model, key: apiKey, prompt: prompt, imagesB64: b64)
        case .anthropic:
            req = anthropicRequest(model: route.model, key: apiKey, prompt: prompt, imagesB64: b64)
        }

        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse else {
                return .failure(.network("réponse inattendue"))
            }
            guard (200..<300).contains(http.statusCode) else {
                // Le corps porte le vrai motif (quota, clé morte, modèle
                // inconnu). Sans lui on ne saurait jamais lequel des trois.
                let body = String(data: data, encoding: .utf8)?.prefix(200) ?? ""
                return .failure(.network("HTTP \(http.statusCode) — \(body)"))
            }
            guard let text = extractText(data, family: route.family) else {
                return .failure(.unreadable("pas de texte dans la réponse"))
            }
            return .success((text, route.slot.displayName))
        } catch {
            return .failure(.network(error.localizedDescription))
        }
    }

    // MARK: - Image

    /// Réduit puis compresse. Une photo d'iPhone fait 12 Mpx : l'envoyer telle
    /// quelle coûte cher, prend des secondes en 4G, et n'améliore en rien la
    /// reconnaissance d'une assiette.
    private static func jpegBase64(_ image: UIImage, maxSide: CGFloat = 768) -> String? {
        let w = image.size.width, h = image.size.height
        guard w > 0, h > 0 else { return nil }
        let scale = min(1, maxSide / max(w, h))
        let size = CGSize(width: w * scale, height: h * scale)
        let renderer = UIGraphicsImageRenderer(size: size)
        let small = renderer.image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        return small.jpegData(compressionQuality: 0.7)?.base64EncodedString()
    }

    // MARK: - Requêtes

    private static let prompt = """
    Tu regardes une photo de repas. Réponds UNIQUEMENT avec un objet JSON, sans \
    texte autour et sans balises de code.

    Format exact :
    {"items":[{"name":"...","grams":0,"preparation":"...","confidence":0.0,"alternatives":["..."],"kcal":0,"protein":0,"carbs":0,"fat":0}],"question":null,"note":"..."}

    Règles :
    - Un élément par aliment VISIBLE, pas un nom de plat global (des légumes \
    sautés dans une poêle ne sont pas une soupe). N'invente pas d'aliment caché.
    - name : en français, court (ex: "Haricots verts"). grams : portion visible \
    estimée, en t'aidant de l'assiette et des couverts.
    - preparation : cru, cuit à l'eau, rôti, frit, sauté, en sauce, en soupe...
    - confidence entre 0 et 1. alternatives : 1 à 3 autres identités plausibles.
    - kcal, protein, carbs, fat : pour la portion de CET élément, nombres entiers.
    - question : une question courte si un détail change beaucoup les calories \
    (huile, sauce, fromage), sinon null.
    - note : une phrase sur ce que tu vois et ton degré de certitude.
    - Si ce n'est pas de la nourriture, renvoie "items": [].
    """

    private static func openAIRequest(url: String, model: String, key: String, prompt: String, imagesB64: [String]) -> URLRequest {
        let payload: [String: Any] = [
            "model": model,
            "max_tokens": 1500,
            "temperature": 0.2,   // une estimation chiffrée n'a pas à être créative
            "messages": [[
                "role": "user",
                "content": [["type": "text", "text": prompt]] + imagesB64.map {
                    ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64,\($0)"]]
                } as [[String: Any]],
            ]],
        ]
        var r = URLRequest(url: URL(string: url)!)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        r.setValue("https://lifeos.app", forHTTPHeaderField: "HTTP-Referer")
        r.setValue("LifeOS", forHTTPHeaderField: "X-Title")
        r.httpBody = try? JSONSerialization.data(withJSONObject: payload)
        r.timeoutInterval = 45      // une image met plus longtemps qu'un texte
        return r
    }

    private static func anthropicRequest(model: String, key: String, prompt: String, imagesB64: [String]) -> URLRequest {
        let payload: [String: Any] = [
            "model": model,
            "max_tokens": 1500,
            "temperature": 0.2,
            "messages": [[
                "role": "user",
                "content": imagesB64.map {
                    ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": $0]]
                } + [["type": "text", "text": prompt]] as [[String: Any]],
            ]],
        ]
        var r = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue(key, forHTTPHeaderField: "x-api-key")
        r.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        r.httpBody = try? JSONSerialization.data(withJSONObject: payload)
        r.timeoutInterval = 45
        return r
    }

    // MARK: - Lecture de la réponse

    private static func extractText(_ data: Data, family: VisionRoute.Family) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        switch family {
        case .openAICompatible:
            guard let choices = json["choices"] as? [[String: Any]],
                  let msg = choices.first?["message"] as? [String: Any] else { return nil }
            return msg["content"] as? String
        case .anthropic:
            guard let blocks = json["content"] as? [[String: Any]] else { return nil }
            return blocks.compactMap { $0["text"] as? String }.joined()
        }
    }

    /// Les modèles ajoutent souvent ```json autour, malgré la consigne. On
    /// récupère donc le premier objet accolades comprises plutôt que d'exiger
    /// une réponse parfaite.
    static func parse(_ text: String) -> Analysis? {
        guard let start = text.firstIndex(of: "{"),
              let end = text.lastIndex(of: "}"), start < end else { return nil }
        let slice = String(text[start...end])
        guard let d = slice.data(using: .utf8),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }

        // Certains modèles renvoient "285", d'autres 285, d'autres 285.0.
        func num(_ o: [String: Any], _ k: String) -> Double {
            if let v = o[k] as? Double { return v }
            if let v = o[k] as? Int { return Double(v) }
            if let s = o[k] as? String { return Double(s.filter { "0123456789.".contains($0) }) ?? 0 }
            return 0
        }
        func item(_ i: [String: Any]) -> Analysis.Item? {
            let name = (i["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !name.isEmpty, name != "Aucun plat détecté" else { return nil }
            let grams = num(i, "grams")
            return Analysis.Item(name: name, grams: grams > 0 ? grams : 150,
                                 preparation: (i["preparation"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                                 confidence: min(1, max(0, i["confidence"] == nil ? 0.7 : num(i, "confidence"))),
                                 alternatives: (i["alternatives"] as? [String] ?? []).filter { !$0.isEmpty && $0 != name },
                                 kcal: max(0, num(i, "kcal")), protein: max(0, num(i, "protein")),
                                 carbs: max(0, num(i, "carbs")), fat: max(0, num(i, "fat")))
        }
        let note = (o["note"] as? String) ?? ""
        let question = (o["question"] as? String).flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
        if let list = o["items"] as? [[String: Any]] {
            return Analysis(items: list.compactMap(item), question: question, note: note)
        }
        // Ancien format (un seul plat): garde lisible, un seul element.
        guard let single = item(o) else { return nil }
        return Analysis(items: [single], question: question, note: note)
    }

    /// Nom du moteur qui a repondu, affiche a cote du resultat.
    @MainActor static var engineName: String? {
        routes.first { AIProviderCredentials.shared.hasKey(for: $0.slot) }.map { "\($0.slot.displayName) (\($0.model))" }
    }
}
