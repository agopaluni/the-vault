//
//  ClaudeStructurer.swift
//  The Vault
//
//  Optional: Claude refines the free, rule-based structure. One request per
//  run: the script text, what each setup was heard covering, its framing,
//  shot-list hints (marked as plans that may not match), the draft, and
//  optionally one small frame per setup. No audio and no video leave the Mac.
//
//  Messages API over raw HTTP (Swift has no official SDK), structured JSON
//  output, server-side fallback on refusals.
//

import Foundation
import AVFoundation
import AppKit

enum ClaudeStructurer {
    static let model = "claude-opus-5-5"
    static let inputPerMillion = 4.0      // USD, Claude Opus 5.5
    static let outputPerMillion = 20.0
    private static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!

    struct Result {
        var plan: StructurePlan
        var costUSD: Double
    }

    enum Failure: LocalizedError {
        case http(Int, String), refused, truncated, unreadable
        var errorDescription: String? {
            switch self {
            case .http(let code, let message): return "Claude returned an error (\(code)): \(message)"
            case .refused: return "Claude declined this request. The free structure is unchanged."
            case .truncated: return "Claude's answer was cut off. Try again without frames."
            case .unreadable: return "Couldn't read Claude's answer. The free structure is unchanged."
            }
        }
    }

    // MARK: Cost

    /// Rough cost before sending (text ≈ 3.5 chars/token, a 512-px frame ≈ 200 tokens).
    static func estimate(promptCharacters: Int, frames: Int) -> Double {
        let input = Double(promptCharacters) / 3.5 + Double(frames) * 200 + 1_500
        let output = 6_000.0    // the plan plus a little thinking at low effort
        return input / 1e6 * inputPerMillion + output / 1e6 * outputPerMillion
    }

    // MARK: Request

    static func refine(prompt: String, frames: [(label: String, jpeg: Data)], apiKey: String) async throws -> Result {
        var content: [[String: Any]] = []
        for f in frames {
            content.append(["type": "text", "text": "Frame from setup \(f.label):"])
            content.append(["type": "image", "source": ["type": "base64", "media_type": "image/jpeg",
                                                         "data": f.jpeg.base64EncodedString()]])
        }
        content.append(["type": "text", "text": prompt])

        let body: [String: Any] = [
            "model": model,
            "max_tokens": 16_000,
            "system": system,
            "messages": [["role": "user", "content": content]],
            "output_config": ["effort": "low", "format": ["type": "json_schema", "schema": schema]],
            "fallbacks": "default"
        ]
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 300
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Failure.unreadable }
        guard status == 200 else {
            let message = ((json["error"] as? [String: Any])?["message"] as? String) ?? "unknown error"
            throw Failure.http(status, message)
        }
        switch json["stop_reason"] as? String {
        case "refusal": throw Failure.refused
        case "max_tokens": throw Failure.truncated
        default: break
        }
        let text = ((json["content"] as? [[String: Any]]) ?? [])
            .filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined()
        guard let planData = text.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: planData) as? [String: Any],
              let plan = parse(obj) else { throw Failure.unreadable }
        let usage = json["usage"] as? [String: Any] ?? [:]
        let cost = Double(usage["input_tokens"] as? Int ?? 0) / 1e6 * inputPerMillion
            + Double(usage["output_tokens"] as? Int ?? 0) / 1e6 * outputPerMillion
        return Result(plan: plan, costUSD: cost)
    }

    // MARK: Prompt

    private static let system = """
    You are an experienced film editor's assistant. Before the edit starts, you propose how a short film's \
    footage should be structured into a rough cut, at the level of camera setups (such as "1B"), never \
    individual takes — the filmmaker picks takes later.

    You get the screenplay (scenes and numbered lines), every setup that was actually shot (what its \
    dialogue was heard covering, its framing, how many takes), optional shot-list notes, and a draft made \
    by simple rules. Trust the footage over the shot list: shoots drift from the plan, so a shot-list note \
    that contradicts what a setup was heard saying is wrong for that setup.

    Rules:
    - One section per script scene, in script order, unless the script intercuts scenes or a match cut \
    calls for weaving them; then you may interleave. Keep scenes with no footage as a section with a card.
    - Use only the setup codes given. A setup may appear many times (cutting back and forth).
    - In dialogue, open on the widest useful setup, then cut between singles / OTS coverage on speaker \
    changes and reactions. Put a run of interlaced coverage in a "group" block titled like \
    "Convo — Kat / Jai". Return to a wider setup for big physical beats.
    - Place inserts, POVs and cutaways where the script's action describes them.
    - "cue" is the short line (or action) where that shot cuts in, quoted from the script, under 60 characters.
    - Use every setup at least once where it fits the story; list any you deliberately leave out (safeties, \
    duplicates) in "unplaced".
    - "summary": two or three sentences on the structure and anything the filmmaker should check \
    (a setup that sounds mis-slated, a scene with thin coverage).
    """

    /// Compact JSON the model reads (no audio, no video).
    static func prompt(script: ScriptBreakdown?, setups: [FilmSetup], placements: [String: SetupPlacement],
                       draft: StructurePlan) -> String {
        var scenes: [[String: Any]] = []
        for s in script?.scenes ?? [] {
            scenes.append(["number": s.number, "heading": s.heading, "intercut": s.intercut,
                           "lines": s.lines.map { l -> [String: Any] in
                               var d: [String: Any] = ["i": l.index, "text": String(l.text.prefix(l.isDialogue ? 300 : 220))]
                               if let c = l.character { d["who"] = c }
                               return d
                           }])
        }
        let shots: [[String: Any]] = setups.map { s in
            var d: [String: Any] = ["code": s.code, "label": s.label, "kind": s.kind.rawValue, "takes": s.takeCount,
                                    "seconds": Int(s.seconds)]
            if let p = placements[s.code] {
                if let scene = p.scene { d["scene"] = scene }
                if let r = p.range { d["covers_lines"] = "\(r.lowerBound)-\(r.upperBound)" }
                d["placed_by"] = p.via.rawValue
                if let w = p.warning { d["warning"] = w }
            }
            if let size = s.shotSize { d["tagged_size"] = size }
            if let n = s.name { d["name"] = n }
            if let r = s.reading {
                d["framing_from_faces"] = r.framingGuess
                let t = r.transcript
                if !t.isEmpty { d["heard"] = String(t.prefix(450)) }
            }
            if let e = s.shotList {
                d["shot_list_plan"] = [e.size, e.description, e.cue].compactMap { $0 }.joined(separator: " | ").prefix(300)
            }
            return d
        }
        let payload: [String: Any] = [
            "script": script == nil ? "none" : scenes,
            "setups": shots,
            "draft": draftJSON(draft)
        ]
        let data = (try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])) ?? Data()
        return "Propose the structure for this film.\n\n" + (String(data: data, encoding: .utf8) ?? "{}")
    }

    private static func draftJSON(_ plan: StructurePlan) -> [[String: Any]] {
        plan.sections.map { s in
            ["title": s.title, "blocks": s.blocks.map { b -> [String: Any] in
                switch b {
                case .shot(let shot): return ["shot": shot.setup]
                case .group(let t, let shots): return ["group": t, "shots": shots.map(\.setup)]
                case .card(let t): return ["card": t]
                }
            }]
        }
    }

    // MARK: Schema (no recursion; groups are one level deep)

    private static let shotSchema: [String: Any] = [
        "type": "object", "additionalProperties": false, "required": ["setup", "cue"],
        "properties": ["setup": ["type": "string"], "cue": ["type": "string"]]
    ]

    static let schema: [String: Any] = [
        "type": "object", "additionalProperties": false, "required": ["summary", "sections", "unplaced"],
        "properties": [
            "summary": ["type": "string"],
            "unplaced": ["type": "array", "items": ["type": "string"]],
            "sections": ["type": "array", "items": [
                "type": "object", "additionalProperties": false, "required": ["title", "note", "blocks"],
                "properties": [
                    "title": ["type": "string"],
                    "note": ["type": "string"],
                    "blocks": ["type": "array", "items": [
                        "type": "object", "additionalProperties": false,
                        "required": ["type", "setup", "cue", "title", "shots"],
                        "properties": [
                            "type": ["type": "string", "enum": ["shot", "group", "card"]],
                            "setup": ["type": "string"],
                            "cue": ["type": "string"],
                            "title": ["type": "string"],
                            "shots": ["type": "array", "items": shotSchema]
                        ]
                    ]]
                ]
            ]]
        ]
    ]

    static func parse(_ obj: [String: Any]) -> StructurePlan? {
        guard let sections = obj["sections"] as? [[String: Any]] else { return nil }
        func shot(_ d: [String: Any]) -> StructurePlan.Shot? {
            guard let setup = d["setup"] as? String, !setup.isEmpty else { return nil }
            let cue = (d["cue"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            return .init(setup: setup, cue: cue)
        }
        let out: [StructurePlan.Section] = sections.map { s in
            let blocks: [StructurePlan.Block] = ((s["blocks"] as? [[String: Any]]) ?? []).compactMap { b in
                switch b["type"] as? String {
                case "group":
                    let shots = ((b["shots"] as? [[String: Any]]) ?? []).compactMap(shot)
                    return shots.isEmpty ? nil : .group(title: (b["title"] as? String) ?? "Group", shots: shots)
                case "card":
                    let t = (b["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? (b["cue"] as? String) ?? "Card"
                    return .card(t)
                default:
                    return shot(b).map { .shot($0) }
                }
            }
            let note = (s["note"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            return .init(title: (s["title"] as? String) ?? "Section", blocks: blocks, note: note)
        }
        return StructurePlan(sections: out, unplaced: (obj["unplaced"] as? [String]) ?? [],
                             summary: (obj["summary"] as? String) ?? "", source: .claude)
    }

    // MARK: Frames

    /// One small JPEG from the middle of a take.
    static func frame(for item: MediaItem) -> Data? {
        guard item.isReadable else { return nil }
        let asset = AVURLAsset(url: item.url)
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 512, height: 512)
        let d = item.duration ?? asset.duration.seconds
        guard d.isFinite, d > 0,
              let cg = try? gen.copyCGImage(at: CMTime(seconds: d * 0.45, preferredTimescale: 600), actualTime: nil)
        else { return nil }
        return NSBitmapImageRep(cgImage: cg).representation(using: .jpeg, properties: [.compressionFactor: 0.6])
    }
}
