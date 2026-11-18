//
//  ClaudeSlateReader.swift
//  The Vault
//
//  Opt-in fallback for clips the on-device pass couldn't settle (blurry slate,
//  conflicting readings, or no slate found). Sends a few frames from the head
//  of the clip, one from the middle (so a no-slate clip can be named from what
//  it shows), tail frames when relevant, plus the on-device transcript as a
//  hint. Spends API credits, so it only runs when the user asks.
//

import Foundation
import AVFoundation
import AppKit

struct AISlateResult {
    var hasSlate: Bool
    var scene: String?
    var take: Int?
    var shotDescription: String?
    var confidence: Double
}

struct ClaudeSlateReader {
    /// Same model as the content tagger, to keep the app's cost profile.
    let modelName = ClaudeContentTagger().modelName

    func read(item: MediaItem, transcript: String?, includeTail: Bool,
              apiKey: String) async throws -> AISlateResult {
        let frames = Self.frames(for: item, includeTail: includeTail)
        guard !frames.isEmpty else { throw AITaggerError.noKeyframes }

        var content: [[String: Any]] = []
        for (label, data) in frames {
            content.append(["type": "text", "text": label])
            content.append(["type": "image",
                            "source": ["type": "base64", "media_type": "image/jpeg",
                                       "data": data.base64EncodedString()]])
        }
        var prompt = "Read the slate for this clip, if there is one, and describe the shot."
        if let transcript, !transcript.isEmpty {
            prompt += "\nOn-device speech recognition heard (may contain errors): \"\(transcript)\""
        }
        content.append(["type": "text", "text": prompt])

        let body: [String: Any] = [
            "model": modelName,
            "max_tokens": 300,
            "system": Self.systemPrompt,
            "output_config": ["format": ["type": "json_schema", "schema": Self.schema]],
            "messages": [["role": "user", "content": content]]
        ]
        let data = try await ClaudeContentTagger.post(body: body, apiKey: apiKey)
        guard let json = ClaudeContentTagger.structuredJSON(from: data) else { throw AITaggerError.badResponse }

        let scene = (json["scene"] as? String)?
            .trimmingCharacters(in: .whitespaces).uppercased()
        let take = (json["take"] as? Int) ?? (json["take"] as? Double).map { Int($0) }
        let desc = (json["shotDescription"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return AISlateResult(hasSlate: json["hasSlate"] as? Bool ?? false,
                             scene: (scene?.isEmpty ?? true) ? nil : scene,
                             take: (take ?? 0) > 0 ? take : nil,
                             shotDescription: (desc?.isEmpty ?? true) ? nil : desc,
                             confidence: json["confidence"] as? Double ?? 0.5)
    }

    // MARK: - Frames

    /// Labeled JPEG frames: head (0.5 s, 1.5 s), middle, and optionally tail.
    static func frames(for item: MediaItem, includeTail: Bool) -> [(String, Data)] {
        guard item.kind == .video, FileManager.default.fileExists(atPath: item.path) else { return [] }
        let asset = AVURLAsset(url: item.url)
        let d = item.duration ?? CMTimeGetSeconds(asset.duration)
        guard d.isFinite, d > 0 else { return [] }

        var wanted: [(String, Double)] = [
            ("Frame at 0.5 s (start of clip):", min(0.5, d)),
            ("Frame at 1.5 s (start of clip):", min(1.5, d)),
            ("Frame from the middle of the clip:", d / 2)
        ]
        if includeTail, d > 4 {
            wanted.append(("Frame 1.5 s before the end:", d - 1.5))
            wanted.append(("Frame 0.5 s before the end:", d - 0.5))
        }

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1024, height: 1024)
        let tolerance = CMTime(seconds: 0.25, preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance

        return wanted.compactMap { label, t in
            guard let cg = try? generator.copyCGImage(at: CMTime(seconds: t, preferredTimescale: 600),
                                                      actualTime: nil),
                  let jpeg = NSBitmapImageRep(cgImage: cg)
                    .representation(using: .jpeg, properties: [.compressionFactor: 0.75]) else { return nil }
            return (label, jpeg)
        }
    }

    // MARK: - Prompt & schema

    private static let systemPrompt =
    """
    You help a film editor log footage. A clip usually begins (or, for a tail \
    slate, ends) with a clapperboard showing SCENE and TAKE, often handwritten, \
    sometimes out of focus, and tail slates are often held upside down. Scenes \
    are a number with an optional letter suffix (e.g. "12", "1B", "34AA"); takes \
    are whole numbers. The 2nd AC usually calls it out loud ("Scene one bravo, \
    take three" = scene 1B, take 3); a transcript may be provided as a hint, but \
    trust a legible slate over a garbled transcript.
    Return:
    - hasSlate: true if any frame shows a slate/clapperboard or the transcript is a slate callout.
    - scene: the scene, uppercase, or "" if unreadable / no slate.
    - take: the take number, or 0 if unreadable / no slate.
    - shotDescription: 2–5 words describing the SHOT ITSELF (use the middle frame, not \
    the slate), e.g. "Wide street at night", "Close-up, Maya laughing".
    - confidence: 0–1 for the scene/take reading.
    Never guess digits you can't see or hear. Respond strictly in the JSON schema.
    """

    private static let schema: [String: Any] = [
        "type": "object",
        "properties": [
            "hasSlate": ["type": "boolean"],
            "scene": ["type": "string"],
            "take": ["type": "integer"],
            "shotDescription": ["type": "string"],
            "confidence": ["type": "number"]
        ],
        "required": ["hasSlate", "scene", "take", "shotDescription", "confidence"],
        "additionalProperties": false
    ]
}
