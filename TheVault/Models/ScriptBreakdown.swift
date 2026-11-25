//
//  ScriptBreakdown.swift
//  The Vault
//
//  What the app knows about a film's script and shot list, and what it heard
//  and saw in the footage — the inputs to "Structure from Script". The script
//  is the backbone; the footage is the truth about what was actually shot;
//  the shot list is an optional hint (shoots drift from it).
//

import Foundation

// MARK: - Script

struct ScriptBreakdown: Codable, Hashable {
    var sourceName: String
    var importedAt: Date
    var scenes: [ScriptScene]

    /// Every line in reading order, with its scene.
    var allLines: [(scene: ScriptScene, line: ScriptLine)] {
        scenes.flatMap { s in s.lines.map { (s, $0) } }
    }
    var characters: [String] {
        var seen: [String] = []
        for s in scenes { for c in s.characters where !seen.contains(c) { seen.append(c) } }
        return seen
    }
    var dialogueCount: Int { scenes.reduce(0) { $0 + $1.lines.filter(\.isDialogue).count } }
}

struct ScriptScene: Codable, Hashable, Identifiable {
    /// The scene number as printed ("1", "12A", "A12"), or its position when unnumbered.
    var number: String
    var heading: String          // "INT. NEW YORK APARTMENT - NIGHT"
    var lines: [ScriptLine]
    /// The script says to intercut this scene with another.
    var intercut: Bool = false

    var id: String { number }
    var characters: [String] {
        var seen: [String] = []
        for l in lines { if let c = l.character, !seen.contains(c) { seen.append(c) } }
        return seen
    }
}

struct ScriptLine: Codable, Hashable {
    /// Position in the whole script (stable across scenes) — used as a timeline.
    var index: Int
    var character: String?       // nil for action
    var text: String
    var isDialogue: Bool { character != nil }
}

// MARK: - Shot list (optional hint)

struct ShotListEntry: Codable, Hashable, Identifiable {
    var code: String             // "1B", "2F" — usually the slate's scene+setup
    var scene: String?           // "1", "3 pt 1"
    var size: String?            // "MCU Kat (OTS Jai)"
    var description: String?     // "What we see"
    var cue: String?             // "'Did you just take my picture?' to 'I'm Kat.'"
    var id: String { code }
}

struct ShotList: Codable, Hashable {
    var sourceName: String
    var importedAt: Date
    var entries: [ShotListEntry]
}

// MARK: - What the footage contains (read on this Mac)

/// The dialogue heard in a take and how it's framed. Read on-device; one
/// representative take per setup is enough to place it against the script.
struct FootageReading: Codable, Hashable {
    static let currentVersion = 1

    struct Segment: Codable, Hashable {
        var start: Double
        var end: Double
        var text: String
    }

    var version: Int = FootageReading.currentVersion
    var segments: [Segment]
    /// Largest face height as a fraction of frame height (median of samples); nil = no faces.
    var faceHeight: Double?
    /// Most faces seen in one sampled frame.
    var faceCount: Int
    /// On-device speech wasn't available, so only framing was read.
    var speechUnavailable: Bool = false

    var transcript: String { segments.map(\.text).joined(separator: " ") }

    /// A rough shot size from the face size — a fallback when nobody tagged it.
    var framingGuess: String {
        guard let h = faceHeight, faceCount > 0 else { return "no faces (insert, POV or wide)" }
        let size: String
        switch h {
        case 0.45...: size = "ECU"
        case 0.28..<0.45: size = "CU"
        case 0.17..<0.28: size = "MCU"
        case 0.09..<0.17: size = "MS"
        case 0.05..<0.09: size = "MWS"
        default: size = "WS"
        }
        return faceCount >= 2 ? "\(size), \(faceCount) people" : size
    }
}

// MARK: - A suggested structure

/// A suggested cut, at the level of setups ("1B"), not takes. Applying it to
/// the Sketch fills each setup with its circled take (or the latest one).
struct StructurePlan: Codable, Hashable {
    struct Shot: Codable, Hashable {
        var setup: String            // a FilmSetup code
        var cue: String?             // the line it cuts in on
    }

    enum Block: Codable, Hashable {
        case shot(Shot)
        case group(title: String, shots: [Shot])   // interlaced coverage — "Convo — Kat / Jai"
        case card(String)                            // a gap: "Scene 5 — no footage"
    }

    struct Section: Codable, Hashable {
        var title: String
        var blocks: [Block]
        var note: String?
    }

    var sections: [Section]
    /// Setups the plan couldn't place (shown, never silently dropped).
    var unplaced: [String]
    var summary: String
    var source: Source

    enum Source: String, Codable { case rules, claude }

    var shotCount: Int {
        sections.reduce(0) { n, s in
            n + s.blocks.reduce(0) { m, b in
                switch b { case .shot: return m + 1; case .group(_, let shots): return m + shots.count; case .card: return m }
            }
        }
    }
}
