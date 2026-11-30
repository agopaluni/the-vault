//
//  AIClient.swift
//  The Vault
//
//  One way to ask a vision model for structured JSON, whichever provider the
//  user brings a key for: Anthropic (Claude), OpenAI (GPT) or Google (Gemini).
//  Every AI feature in the app (reading slates, tagging content, refining the
//  structure from a script) builds an `AIRequest` and gets a JSON object back.
//
//  Raw HTTPS via URLSession (none of the three ships an official Swift SDK).
//  Keys come from the Keychain per call and are only sent to that provider.
//

import Foundation

enum AIProvider: String, CaseIterable, Identifiable, Codable {
    case anthropic, openai, gemini
    var id: String { rawValue }

    /// What people call it ("Ask Claude", "Ask GPT", "Ask Gemini").
    var shortName: String {
        switch self { case .anthropic: return "Claude"; case .openai: return "GPT"; case .gemini: return "Gemini" }
    }
    var company: String {
        switch self { case .anthropic: return "Anthropic"; case .openai: return "OpenAI"; case .gemini: return "Google" }
    }
    var keyPlaceholder: String {
        switch self { case .anthropic: return "sk-ant-…"; case .openai: return "sk-…"; case .gemini: return "AIza…" }
    }
    var keysURL: URL {
        switch self {
        case .anthropic: return URL(string: "https://console.anthropic.com/settings/keys")!
        case .openai: return URL(string: "https://platform.openai.com/api-keys")!
        case .gemini: return URL(string: "https://aistudio.google.com/apikey")!
        }
    }
    /// Keychain account for this provider's key ("anthropic" predates the others).
    var keychainAccount: String { rawValue }
}

/// The jobs AI can do in the app. Each can use a different provider/model.
enum AITask: String, CaseIterable, Identifiable {
    case slates, tagging, structure
    var id: String { rawValue }
    var title: String {
        switch self {
        case .slates: return "Read slates"
        case .tagging: return "Tag content"
        case .structure: return "Refine structure"
        }
    }
    var detail: String {
        switch self {
        case .slates: return "Ask AI on clips the Mac couldn't read. A few frames per clip."
        case .tagging: return "Describe what's in each shot. A few frames per clip."
        case .structure: return "Build the sketch from your script. One large request."
        }
    }
    /// Which tier to suggest when a key is first added.
    var suggestsAccurate: Bool { self == .structure }
}

/// A provider + model the user picked for a task, with its key, ready to call.
struct AIConfig {
    let provider: AIProvider
    let model: String
    let apiKey: String
    /// e.g. "claude-haiku-5-5 (Claude)" — recorded on results and shown in consent text.
    var label: String { "\(model) (\(provider.shortName))" }
}

struct AIRequest {
    /// Labelled images, in order ("Frame at 0.5 s", JPEG data).
    var images: [(label: String, jpeg: Data)] = []
    var system: String
    var prompt: String
    /// JSON Schema for the reply: an object, every property required,
    /// `additionalProperties: false` (the strictest form all three accept).
    var schema: [String: Any]
    var maxTokens: Int = 1024
    /// Larger jobs (the structure) think harder where the provider allows.
    var heavy = false
}

struct AIResponse {
    var json: [String: Any]
    var inputTokens: Int
    var outputTokens: Int
}

enum AIError: LocalizedError {
    case noKey(AIProvider)
    case invalidKey(AIProvider)
    case http(AIProvider, Int, String)
    case refused(AIProvider)
    case truncated(AIProvider)
    case badResponse(AIProvider)
    case noKeyframes

    var errorDescription: String? {
        switch self {
        case .noKey(let p): return "Add a \(p.company) API key in Settings ▸ AI."
        case .invalidKey(let p): return "\(p.company) didn't accept the API key. Check Settings ▸ AI."
        case .http(let p, let code, let msg): return "\(p.shortName) returned an error (\(code)): \(msg)"
        case .refused(let p): return "\(p.shortName) declined this request."
        case .truncated(let p): return "\(p.shortName)'s answer was cut off. Try again with fewer frames."
        case .badResponse(let p): return "Couldn't read \(p.shortName)'s answer."
        case .noKeyframes: return "Couldn't read frames for a clip."
        }
    }
    /// Stop a batch instead of failing clip after clip.
    var stopsBatch: Bool {
        switch self { case .noKey, .invalidKey: return true; default: return false }
    }
}

enum AIClient {

    static func send(_ request: AIRequest, using config: AIConfig) async throws -> AIResponse {
        guard !config.apiKey.isEmpty else { throw AIError.noKey(config.provider) }
        switch config.provider {
        case .anthropic: return try await anthropic(request, config)
        case .openai: return try await openAI(request, config)
        case .gemini: return try await gemini(request, config)
        }
    }

    // MARK: Anthropic — Messages API with structured outputs

    private static func anthropic(_ r: AIRequest, _ c: AIConfig) async throws -> AIResponse {
        var content: [[String: Any]] = []
        for image in r.images {
            content.append(["type": "text", "text": image.label])
            content.append(["type": "image", "source": ["type": "base64", "media_type": "image/jpeg",
                                                         "data": image.jpeg.base64EncodedString()]])
        }
        content.append(["type": "text", "text": r.prompt])
        var output: [String: Any] = ["format": ["type": "json_schema", "schema": r.schema]]
        // Current Claude models think adaptively; keep quick jobs quick.
        output["effort"] = r.heavy ? "medium" : "low"
        var body: [String: Any] = [
            "model": c.model,
            "max_tokens": r.maxTokens,
            "system": r.system,
            "messages": [["role": "user", "content": content]],
            "output_config": output
        ]
        var headers = ["x-api-key": c.apiKey, "anthropic-version": "2026-10-21"]
        // Opus / Sonnet 5.5: retry a safety refusal on the fallback model server-side.
        if c.model.hasPrefix("claude-opus-5") || c.model.hasPrefix("claude-sonnet-5-5") || c.model.hasPrefix("claude-fable") {
            body["fallbacks"] = "default"
            headers["anthropic-beta"] = "server-side-fallback-2026-07-01"
        }
        let root = try await post(URL(string: "https://api.anthropic.com/v1/messages")!,
                                  body: body, headers: headers, provider: .anthropic, timeout: r.heavy ? 300 : 90)
        switch root["stop_reason"] as? String {
        case "refusal": throw AIError.refused(.anthropic)
        case "max_tokens": throw AIError.truncated(.anthropic)
        default: break
        }
        let text = ((root["content"] as? [[String: Any]]) ?? [])
            .filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined()
        let usage = root["usage"] as? [String: Any] ?? [:]
        return AIResponse(json: try object(text, .anthropic),
                          inputTokens: usage["input_tokens"] as? Int ?? 0,
                          outputTokens: usage["output_tokens"] as? Int ?? 0)
    }

    // MARK: OpenAI — Chat Completions with a strict JSON schema

    private static func openAI(_ r: AIRequest, _ c: AIConfig) async throws -> AIResponse {
        var content: [[String: Any]] = []
        for image in r.images {
            content.append(["type": "text", "text": image.label])
            content.append(["type": "image_url",
                            "image_url": ["url": "data:image/jpeg;base64,\(image.jpeg.base64EncodedString())",
                                          "detail": "auto"]])
        }
        content.append(["type": "text", "text": r.prompt])
        let body: [String: Any] = [
            "model": c.model,
            "max_completion_tokens": r.maxTokens,
            "messages": [["role": "system", "content": r.system],
                         ["role": "user", "content": content]],
            "response_format": ["type": "json_schema",
                                "json_schema": ["name": "result", "strict": true, "schema": r.schema]]
        ]
        let root = try await post(URL(string: "https://api.openai.com/v1/chat/completions")!,
                                  body: body, headers: ["Authorization": "Bearer \(c.apiKey)"],
                                  provider: .openai, timeout: r.heavy ? 300 : 90)
        guard let choice = (root["choices"] as? [[String: Any]])?.first,
              let message = choice["message"] as? [String: Any] else { throw AIError.badResponse(.openai) }
        if let refusal = message["refusal"] as? String, !refusal.isEmpty { throw AIError.refused(.openai) }
        if choice["finish_reason"] as? String == "length" { throw AIError.truncated(.openai) }
        let usage = root["usage"] as? [String: Any] ?? [:]
        return AIResponse(json: try object(message["content"] as? String ?? "", .openai),
                          inputTokens: usage["prompt_tokens"] as? Int ?? 0,
                          outputTokens: usage["completion_tokens"] as? Int ?? 0)
    }

    // MARK: Google — Gemini generateContent with a JSON schema

    private static func gemini(_ r: AIRequest, _ c: AIConfig) async throws -> AIResponse {
        var parts: [[String: Any]] = []
        for image in r.images {
            parts.append(["text": image.label])
            parts.append(["inline_data": ["mime_type": "image/jpeg", "data": image.jpeg.base64EncodedString()]])
        }
        parts.append(["text": r.prompt])
        let model = c.model.hasPrefix("models/") ? String(c.model.dropFirst(7)) : c.model
        guard let escaped = model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(escaped):generateContent")
        else { throw AIError.badResponse(.gemini) }
        let body: [String: Any] = [
            "systemInstruction": ["parts": [["text": r.system]]],
            "contents": [["role": "user", "parts": parts]],
            "generationConfig": ["responseMimeType": "application/json",
                                 "responseJsonSchema": r.schema,
                                 "maxOutputTokens": r.maxTokens]
        ]
        let root = try await post(url, body: body, headers: ["x-goog-api-key": c.apiKey],
                                  provider: .gemini, timeout: r.heavy ? 300 : 90)
        guard let candidate = (root["candidates"] as? [[String: Any]])?.first else {
            if (root["promptFeedback"] as? [String: Any])?["blockReason"] != nil { throw AIError.refused(.gemini) }
            throw AIError.badResponse(.gemini)
        }
        switch candidate["finishReason"] as? String {
        case "MAX_TOKENS": throw AIError.truncated(.gemini)
        case "SAFETY", "PROHIBITED_CONTENT", "BLOCKLIST", "RECITATION": throw AIError.refused(.gemini)
        default: break
        }
        let text = (((candidate["content"] as? [String: Any])?["parts"] as? [[String: Any]]) ?? [])
            .compactMap { $0["text"] as? String }.joined()
        let usage = root["usageMetadata"] as? [String: Any] ?? [:]
        return AIResponse(json: try object(text, .gemini),
                          inputTokens: usage["promptTokenCount"] as? Int ?? 0,
                          outputTokens: usage["candidatesTokenCount"] as? Int ?? 0)
    }

    // MARK: Model lists (Settings ▸ AI)

    /// Models this key can use, newest first, filtered to ones that make sense here.
    static func listModels(_ provider: AIProvider, apiKey: String) async throws -> [String] {
        switch provider {
        case .anthropic:
            let root = try await get(URL(string: "https://api.anthropic.com/v1/models?limit=100")!,
                                     headers: ["x-api-key": apiKey, "anthropic-version": "2026-10-21"], provider: provider)
            return ((root["data"] as? [[String: Any]]) ?? []).compactMap { $0["id"] as? String }
        case .openai:
            let root = try await get(URL(string: "https://api.openai.com/v1/models")!,
                                     headers: ["Authorization": "Bearer \(apiKey)"], provider: provider)
            let skip = ["audio", "realtime", "tts", "transcribe", "search", "embedding", "moderation",
                        "image", "dall-e", "whisper", "instruct", "codex", "computer"]
            return ((root["data"] as? [[String: Any]]) ?? [])
                .sorted { ($0["created"] as? Int ?? 0) > ($1["created"] as? Int ?? 0) }
                .compactMap { $0["id"] as? String }
                .filter { id in (id.hasPrefix("gpt-") || id.hasPrefix("o")) && !skip.contains { id.contains($0) } }
        case .gemini:
            let root = try await get(URL(string: "https://generativelanguage.googleapis.com/v1beta/models?pageSize=200")!,
                                     headers: ["x-goog-api-key": apiKey], provider: provider)
            return ((root["models"] as? [[String: Any]]) ?? [])
                .filter { (($0["supportedGenerationMethods"] as? [String]) ?? []).contains("generateContent") }
                .compactMap { ($0["name"] as? String).map { $0.hasPrefix("models/") ? String($0.dropFirst(7)) : $0 } }
                .filter { $0.hasPrefix("gemini") && !$0.contains("embedding") && !$0.contains("tts")
                          && !$0.contains("image") && !$0.contains("live") }
                .reversed()
        }
    }

    // MARK: HTTP

    private static func post(_ url: URL, body: [String: Any], headers: [String: String],
                             provider: AIProvider, timeout: TimeInterval) async throws -> [String: Any] {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        for (k, v) in headers { request.setValue(v, forHTTPHeaderField: k) }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return try await perform(request, provider: provider)
    }

    private static func get(_ url: URL, headers: [String: String], provider: AIProvider) async throws -> [String: Any] {
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        for (k, v) in headers { request.setValue(v, forHTTPHeaderField: k) }
        return try await perform(request, provider: provider)
    }

    private static func perform(_ request: URLRequest, provider: AIProvider) async throws -> [String: Any] {
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard status == 200 else {
            if status == 401 || status == 403 || (provider == .gemini && status == 400 && message(root).contains("API key")) {
                throw AIError.invalidKey(provider)
            }
            throw AIError.http(provider, status, message(root))
        }
        guard let root else { throw AIError.badResponse(provider) }
        return root
    }

    private static func message(_ root: [String: Any]?) -> String {
        if let error = root?["error"] as? [String: Any], let m = error["message"] as? String { return m }
        if let m = root?["error"] as? String { return m }
        return "unknown error"
    }

    private static func object(_ text: String, _ provider: AIProvider) throws -> [String: Any] {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Tolerate a fenced reply from a model that ignored the JSON-only format.
        if s.hasPrefix("```") {
            s = s.drop { $0 != "\n" }.dropFirst().description
            if let end = s.range(of: "```", options: .backwards) { s = String(s[..<end.lowerBound]) }
        }
        guard let data = s.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw AIError.badResponse(provider)
        }
        return obj
    }
}

/// Suggested models and known prices. The lists in Settings come live from
/// each provider; these are only the starting suggestions and the cost
/// estimate before sending. Unknown models get no dollar estimate.
enum AIModelCatalog {
    struct Suggestion { let fast: String; let accurate: String }

    static func suggestion(for provider: AIProvider) -> Suggestion {
        switch provider {
        case .anthropic: return Suggestion(fast: "claude-haiku-5-5", accurate: "claude-opus-5-5")
        case .openai: return Suggestion(fast: "gpt-5.6-luna", accurate: "gpt-5.6-terra")
        case .gemini: return Suggestion(fast: "gemini-3.8-flash", accurate: "gemini-3.1-pro-preview")
        }
    }

    /// USD per million tokens (input, output), as published November 2026.
    static func price(_ model: String) -> (input: Double, output: Double)? {
        let table: [String: (Double, Double)] = [
            "claude-haiku-5-5": (0.10, 0.50), "claude-sonnet-5-5": (2, 10), "claude-opus-5-5": (4, 20),
            "claude-haiku-4-5": (1, 5),
            "gpt-5.6-luna": (0.20, 1.20), "gpt-5.6-terra": (2, 12), "gpt-6-astra": (10, 50),
        ]
        return table[model].map { (input: $0.0, output: $0.1) }
    }

    /// Rough cost of a request before sending, or nil when the price is unknown.
    static func estimate(model: String, inputTokens: Int, outputTokens: Int) -> Double? {
        guard let p = price(model) else { return nil }
        return Double(inputTokens) / 1e6 * p.input + Double(outputTokens) / 1e6 * p.output
    }

    /// Plain-language size class used in Settings to explain the trade-off.
    static func tier(_ model: String) -> String {
        let m = model.lowercased()
        if ["haiku", "flash", "luna", "mini", "nano", "lite"].contains(where: m.contains) { return "Fast, cheap" }
        if ["opus", "astra", "pro", "fable"].contains(where: m.contains) { return "Most accurate, slowest" }
        return "Balanced"
    }
}
