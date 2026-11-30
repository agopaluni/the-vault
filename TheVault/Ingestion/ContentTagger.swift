//
//  ContentTagger.swift
//  The Vault
//
//  Optional AI pass that describes what's in a clip: 1–3 downsampled keyframes
//  to the model the user chose for "Tag content" (Claude, GPT or Gemini, via
//  AIClient), answered as JSON in a fixed schema. The enrichment service runs
//  several in parallel.
//

import Foundation

struct AITagResult {
    var contentTags: Set<ContentTag>
    var sceneDescription: String?
    var confidence: Double?
}

enum ContentTagger {
    static func tag(keyframes: [Data], mediaKind: MediaKind, ai: AIConfig) async throws -> AITagResult {
        guard !keyframes.isEmpty else { throw AIError.noKeyframes }
        let request = AIRequest(
            images: keyframes.enumerated().map { ("Frame \($0.offset + 1):", $0.element) },
            system: systemPrompt, prompt: userPrompt(for: mediaKind), schema: schema, maxTokens: 4096)
        let parsed = try await AIClient.send(request, using: ai).json
        let rawTags = parsed["contentTags"] as? [String] ?? []
        return AITagResult(contentTags: Set(rawTags.compactMap { ContentTag(rawValue: $0) }),
                           sceneDescription: parsed["sceneDescription"] as? String,
                           confidence: (parsed["confidence"] as? NSNumber)?.doubleValue)
    }

    // MARK: - Prompt & schema

    static let systemPrompt =
    """
    You are a footage-logging assistant for a filmmaker. Given a few frames from \
    one clip, classify the shot using ONLY these content tags:
    - talkingHead: a person's face is the subject, addressing camera.
    - bRoll: establishing / landscape / object / cutaway with no primary subject speaking.
    - inMotion: the camera is clearly handheld or moving.
    - driving: shot from inside or of a moving vehicle.
    - dialoguePresent: people are likely talking / conversation implied.
    - silent: no implied speech.
    Choose every tag that applies. Be conservative — only include a tag you are \
    reasonably confident about. Respond strictly in the required JSON schema.
    """

    static func userPrompt(for kind: MediaKind) -> String {
        "These are keyframes from a single \(kind == .video ? "video clip" : "photo"). "
        + "Return the applicable content tags, a short scene description, and your confidence (0–1)."
    }

    static let schema: [String: Any] = [
        "type": "object",
        "properties": [
            "contentTags": [
                "type": "array",
                "items": ["type": "string",
                          "enum": ContentTag.allCases.map(\.rawValue)]
            ],
            "sceneDescription": ["type": "string"],
            "confidence": ["type": "number"]
        ],
        "required": ["contentTags", "sceneDescription", "confidence"],
        "additionalProperties": false
    ]
}
