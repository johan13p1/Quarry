import Foundation

// MARK: - Anbieter

/// Ein Ort, an dem ein Schlüssel gilt.
///
/// Quarry spricht zwei API-Sprachen: Anthropic Messages und Chat Completions.
/// Die zweite spricht praktisch der ganze Rest der Landschaft, von OpenRouter
/// über Groq bis zum Ollama auf dem eigenen Rechner. Was einen Anbieter vom
/// nächsten unterscheidet, ist darum fast nie Code, sondern nur Endpunkt,
/// Schlüsselformat und gelegentlich eine Kopfzeile.
///
/// Genau das steht hier — als Liste an einer Stelle, nicht als Sonderfälle in
/// den Clients verstreut. Ein neuer Anbieter ist damit ein Eintrag, kein
/// Umbau, und wer die App selbst übersetzt, trägt seinen eigenen genauso ein.
/// Freitext bleibt daneben immer möglich: die Liste ist eine Abkürzung, keine
/// Schranke.
struct Provider: Identifiable, Hashable, Sendable {

    /// Wonach die Auswahl gruppiert ist.
    enum Kind: String, CaseIterable, Sendable {
        /// Wer die Modelle selbst baut.
        case direct
        /// Wer fremde Modelle weiterreicht — Router und Hoster.
        case gateway
        /// Was auf dem eigenen Rechner läuft.
        case local
        /// Alles andere, von Hand eingetragen.
        case custom

        var title: String {
            switch self {
            case .direct: return "Model makers"
            case .gateway: return "Routers & hosts"
            case .local: return "On this Mac"
            case .custom: return "Anything else"
            }
        }
    }

    /// Stabil, wird im Modellprofil abgelegt. Nie ändern — sonst finden
    /// gespeicherte Profile ihren Anbieter nicht wieder.
    var id: String
    var name: String
    var kind: Kind
    var flavor: APIFlavor
    /// Leer nur beim freien Eintrag; sonst der Endpunkt ohne Pfadanhang.
    var baseURL: String
    /// Eine Zeile darüber, wofür man hier ist.
    var note: String
    /// Wo es den Schlüssel gibt. Der Knopf im Dialog führt dorthin.
    var keysURL: String?
    /// Platzhalter im Schlüsselfeld — hilft beim Erkennen, ob der Richtige
    /// in der Zwischenablage lag.
    var keyPlaceholder: String = "…"
    /// Platzhalter im ID-Feld.
    var exampleModel: String = ""
    /// Lokale Server fragen nicht nach einem Schlüssel.
    var needsKey: Bool = true
    /// Ob der Anbieter `/models` beantwortet. Wo nicht, wird die ID getippt.
    var listsModels: Bool = true
    /// Eigenheiten jenseits des Schlüssels. Gehen bei jeder Anfrage mit.
    var extraHeaders: [String: String] = [:]

    var host: String { URL(string: baseURL)?.host ?? baseURL }

    /// Kurzform für Listen. Der Port gehört dazu — er ist bei den lokalen
    /// Servern das Einzige, was sie unterscheidet.
    var hostLabel: String {
        guard let url = URL(string: baseURL), let host = url.host else { return baseURL }
        return url.port.map { "\(host):\($0)" } ?? host
    }
}

// MARK: - Die Liste

extension Provider {

    /// Kennung des lokalen Ollama. Steht als Konstante da, weil an ihr
    /// hängt, welche Profile aus dem Ollama-Bereich stammen.
    static let ollamaID = "ollama"

    /// Kennung eines Ollama hinter einem Quarry Outpost.
    ///
    /// Ein eigener Anbieter, nicht derselbe wie oben, und der Unterschied
    /// ist genau einer: Das Ollama auf diesem Mac will keinen Schlüssel, das
    /// hinter einem Outpost verlangt einen. Beides in einen Eintrag zu
    /// zwängen hieße, die Regel aufzuweichen, die verhindert, dass ein
    /// gespeicherter Schlüssel an einen schlüssellosen Endpunkt gerät.
    static let outpostID = "outpost"

    /// Voreinstellung des Dialogs.
    static let anthropic = Provider(
        id: "anthropic",
        name: "Anthropic",
        kind: .direct,
        flavor: .anthropic,
        baseURL: "https://api.anthropic.com",
        note: "Claude, straight from the source.",
        keysURL: "https://console.anthropic.com/settings/keys",
        keyPlaceholder: "sk-ant-…",
        exampleModel: "claude-opus-5")

    /// Freier Eintrag für alles, was hier nicht steht: eigener Server,
    /// Firmen-Proxy, ein Anbieter von morgen.
    static let customOpenAI = Provider(
        id: "custom-openai",
        name: "Custom endpoint",
        kind: .custom,
        flavor: .openAI,
        baseURL: "",
        note: "Anything that speaks one of the two APIs. Endpoint and key are yours.",
        keysURL: nil,
        exampleModel: "model-id")

    static let all: [Provider] = [
        anthropic,

        Provider(
            id: "openai",
            name: "OpenAI",
            kind: .direct,
            flavor: .openAI,
            baseURL: "https://api.openai.com/v1",
            note: "GPT models, straight from the source.",
            keysURL: "https://platform.openai.com/api-keys",
            keyPlaceholder: "sk-…",
            exampleModel: "gpt-4o"),

        Provider(
            id: "google",
            name: "Google AI Studio",
            kind: .direct,
            flavor: .openAI,
            baseURL: "https://generativelanguage.googleapis.com/v1beta/openai",
            note: "Gemini through Google's OpenAI-compatible layer.",
            keysURL: "https://aistudio.google.com/apikey",
            keyPlaceholder: "AIza…",
            exampleModel: "gemini-2.5-pro"),

        Provider(
            id: "xai",
            name: "xAI",
            kind: .direct,
            flavor: .openAI,
            baseURL: "https://api.x.ai/v1",
            note: "Grok.",
            keysURL: "https://console.x.ai",
            keyPlaceholder: "xai-…",
            exampleModel: "grok-4"),

        Provider(
            id: "mistral",
            name: "Mistral",
            kind: .direct,
            flavor: .openAI,
            baseURL: "https://api.mistral.ai/v1",
            note: "Mistral and Codestral, from France.",
            keysURL: "https://console.mistral.ai/api-keys",
            exampleModel: "mistral-large-latest"),

        Provider(
            id: "deepseek",
            name: "DeepSeek",
            kind: .direct,
            flavor: .openAI,
            baseURL: "https://api.deepseek.com/v1",
            note: "DeepSeek Chat and Reasoner.",
            keysURL: "https://platform.deepseek.com/api_keys",
            keyPlaceholder: "sk-…",
            exampleModel: "deepseek-chat"),

        Provider(
            id: "zai",
            name: "Z.AI",
            kind: .direct,
            flavor: .openAI,
            baseURL: "https://api.z.ai/api/paas/v4",
            note: "GLM.",
            keysURL: "https://z.ai/manage-apikey/apikey-list",
            exampleModel: "glm-4.6"),

        Provider(
            id: "moonshot",
            name: "Moonshot",
            kind: .direct,
            flavor: .openAI,
            baseURL: "https://api.moonshot.ai/v1",
            note: "Kimi.",
            keysURL: "https://platform.moonshot.ai/console/api-keys",
            keyPlaceholder: "sk-…",
            exampleModel: "kimi-k2-0905-preview"),

        Provider(
            id: "openrouter",
            name: "OpenRouter",
            kind: .gateway,
            flavor: .openAI,
            baseURL: "https://openrouter.ai/api/v1",
            note: "Hundreds of models from many providers on one key.",
            keysURL: "https://openrouter.ai/keys",
            keyPlaceholder: "sk-or-v1-…",
            exampleModel: "anthropic/claude-opus-4.1",
            // Attribution auf der Bestenliste drüben. Kostet nichts,
            // und der Anbieter bittet ausdrücklich darum.
            extraHeaders: ["X-Title": "Quarry"]),

        Provider(
            id: "groq",
            name: "Groq",
            kind: .gateway,
            flavor: .openAI,
            baseURL: "https://api.groq.com/openai/v1",
            note: "Open models, very fast.",
            keysURL: "https://console.groq.com/keys",
            keyPlaceholder: "gsk_…",
            exampleModel: "llama-3.3-70b-versatile"),

        Provider(
            id: "cerebras",
            name: "Cerebras",
            kind: .gateway,
            flavor: .openAI,
            baseURL: "https://api.cerebras.ai/v1",
            note: "Open models on their own silicon.",
            keysURL: "https://cloud.cerebras.ai",
            keyPlaceholder: "csk-…",
            exampleModel: "llama-3.3-70b"),

        Provider(
            id: "together",
            name: "Together AI",
            kind: .gateway,
            flavor: .openAI,
            baseURL: "https://api.together.xyz/v1",
            note: "A broad catalogue of open weights.",
            keysURL: "https://api.together.xyz/settings/api-keys",
            exampleModel: "meta-llama/Llama-3.3-70B-Instruct-Turbo"),

        Provider(
            id: "fireworks",
            name: "Fireworks",
            kind: .gateway,
            flavor: .openAI,
            baseURL: "https://api.fireworks.ai/inference/v1",
            note: "Open weights, tuned for throughput.",
            keysURL: "https://fireworks.ai/account/api-keys",
            keyPlaceholder: "fw_…",
            exampleModel: "accounts/fireworks/models/llama-v3p3-70b-instruct"),

        Provider(
            id: "deepinfra",
            name: "DeepInfra",
            kind: .gateway,
            flavor: .openAI,
            baseURL: "https://api.deepinfra.com/v1/openai",
            note: "Open weights, billed per token.",
            keysURL: "https://deepinfra.com/dash/api_keys",
            exampleModel: "meta-llama/Llama-3.3-70B-Instruct"),

        Provider(
            id: "nvidia",
            name: "NVIDIA NIM",
            kind: .gateway,
            flavor: .openAI,
            baseURL: "https://integrate.api.nvidia.com/v1",
            note: "Other makers' models on NVIDIA's endpoint.",
            keysURL: "https://build.nvidia.com",
            keyPlaceholder: "nvapi-…",
            exampleModel: "z-ai/glm-5.2"),

        Provider(
            id: "perplexity",
            name: "Perplexity",
            kind: .gateway,
            flavor: .openAI,
            baseURL: "https://api.perplexity.ai",
            note: "Sonar, with web search built into the model.",
            keysURL: "https://www.perplexity.ai/settings/api",
            keyPlaceholder: "pplx-…",
            exampleModel: "sonar-pro",
            // Kein `/models` — die ID kommt aus der Dokumentation.
            listsModels: false),

        Provider(
            id: "ollama",
            name: "Ollama",
            kind: .local,
            flavor: .openAI,
            baseURL: "http://localhost:11434/v1",
            note: "Runs on this Mac. No key, no bill.",
            keysURL: nil,
            exampleModel: "llama3.3",
            needsKey: false),

        Provider(
            id: outpostID,
            name: "Quarry Outpost",
            kind: .local,
            flavor: .openAI,
            // Leer: Die Adresse gehört dem einzelnen Rechner, nicht dem
            // Anbieter — jeder Outpost im Netz hat seine eigene.
            baseURL: "",
            note: "Ollama on another machine at home, through Quarry Outpost.",
            keysURL: nil,
            exampleModel: "qwen3:8b"),

        Provider(
            id: "lmstudio",
            name: "LM Studio",
            kind: .local,
            flavor: .openAI,
            baseURL: "http://localhost:1234/v1",
            note: "The local server LM Studio starts.",
            keysURL: nil,
            exampleModel: "local-model",
            needsKey: false),

        Provider(
            id: "llamacpp",
            name: "llama.cpp",
            kind: .local,
            flavor: .openAI,
            baseURL: "http://localhost:8080/v1",
            note: "llama-server, as it ships.",
            keysURL: nil,
            exampleModel: "local-model",
            needsKey: false),

        Provider(
            id: "vllm",
            name: "vLLM",
            kind: .local,
            flavor: .openAI,
            baseURL: "http://localhost:8000/v1",
            note: "Your own vLLM server, here or on the network.",
            keysURL: nil,
            exampleModel: "local-model",
            needsKey: false),

        customOpenAI,

        Provider(
            id: "custom-anthropic",
            name: "Custom Anthropic endpoint",
            kind: .custom,
            flavor: .anthropic,
            baseURL: "",
            note: "A proxy or clone that speaks the Messages API.",
            keysURL: nil,
            exampleModel: "claude-opus-5"),
    ]

    /// Nach gespeicherter Kennung. Unbekannt heißt: Eintrag stammt aus einer
    /// Fassung, die diesen Anbieter noch nicht kannte.
    static func find(_ id: String?) -> Provider? {
        guard let id else { return nil }
        return all.first { $0.id == id }
    }

    /// Für Profile ohne Kennung: am Endpunkt wiedererkennen. Damit bekommen
    /// auch Einträge aus älteren Fassungen ihren Namen zurück, ohne dass die
    /// gespeicherte Datei angefasst werden muss.
    static func matching(baseURL: String, flavor: APIFlavor) -> Provider? {
        let host = URL(string: baseURL)?.host
        return all.first { candidate in
            candidate.flavor == flavor
                && !candidate.baseURL.isEmpty
                && (candidate.baseURL == baseURL || (host != nil && candidate.host == host))
        }
    }

    /// Reihenfolge der Auswahl: Gruppen wie in `Kind`, innerhalb wie hier
    /// eingetragen.
    static func grouped() -> [Group] {
        Kind.allCases.compactMap { kind in
            let members = all.filter { $0.kind == kind }
            return members.isEmpty ? nil : Group(kind: kind, providers: members)
        }
    }

    /// Eine Gruppe der Auswahl.
    struct Group: Identifiable, Hashable, Sendable {
        var kind: Kind
        var providers: [Provider]

        var id: String { kind.rawValue }
        var title: String { kind.title }
    }
}
