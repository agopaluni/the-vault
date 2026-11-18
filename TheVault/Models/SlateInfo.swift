//
//  SlateInfo.swift
//  The Vault
//
//  Scene / take identification for narrative ("Film") footage. A clip's slate
//  is read from the picture (the clapperboard in the first frames) and from the
//  audio (the 2nd AC's spoken callout, "Scene 1B, take 1"), falling back to a
//  tail slate at the end of the clip. Like all analysis this is a suggestion:
//  `MediaItem.slateOverride` always wins, and original files are never renamed.
//

import Foundation

/// A raw, possibly partial reading from one modality (picture or audio).
struct SlateReading: Codable, Hashable {
    var scene: String?
    var take: Int?

    var isEmpty: Bool { scene == nil && take == nil }
    var isComplete: Bool { scene != nil && take != nil }

    var label: String {
        switch (scene, take) {
        case let (s?, t?): return "\(s) T\(t)"
        case let (s?, nil): return "\(s) T?"
        case let (nil, t?): return "? T\(t)"
        default: return "—"
        }
    }
}

/// A resolved scene/take, e.g. Scene "1B", Take 1 → "1B T1".
struct SceneTake: Codable, Hashable, Comparable {
    var scene: String
    var take: Int?

    init(scene: String, take: Int?) {
        self.scene = scene.uppercased()
        self.take = take
    }

    /// Compact editor notation: "1B T1".
    var label: String { take.map { "\(scene) T\($0)" } ?? "\(scene) T?" }

    /// Spoken-style notation: "Scene 1B, Take 1".
    var longLabel: String { take.map { "Scene \(scene), Take \($0)" } ?? "Scene \(scene)" }

    /// Filesystem-safe export stem: "1B_T1".
    var fileStem: String { take.map { "\(scene)_T\($0)" } ?? "\(scene)_T" }

    /// Valid scene names: a number with optional letters and an add-in
    /// sub-number — "4", "12A", "34AA", "1B2" (a scene added after 1B) — or a
    /// letter-prefixed added scene, "A12".
    static let scenePattern = #"^[A-Z]?[0-9]{1,4}(?:[A-Z]{1,3}[0-9]{0,2}){0,2}$"#

    /// Uppercased, spaces removed, or nil if it isn't a scene name.
    static func normalizedScene(_ raw: String) -> String? {
        let t = raw.uppercased().filter { !$0.isWhitespace && $0 != "-" && $0 != "." }
        return t.range(of: scenePattern, options: .regularExpression) != nil ? t : nil
    }

    /// "1B2" → [1, "B", 2] for natural ordering.
    private enum Run: Equatable { case num(Int), alpha(String) }
    private static func runs(_ s: String) -> [Run] {
        var out: [Run] = []
        var cur = ""
        func flush() {
            guard !cur.isEmpty else { return }
            out.append(Int(cur).map(Run.num) ?? .alpha(cur)); cur = ""
        }
        for ch in s {
            if let last = cur.last, last.isNumber != ch.isNumber { flush() }
            cur.append(ch)
        }
        flush()
        return out
    }

    /// Natural scene order: 2 < 12 < 12A < 12B < 12AA, and 1B < 1B2 < 1C.
    /// Scenes that start with a letter ("A12", "INSERT") come after numbered ones.
    static func sceneLess(_ a: String, _ b: String) -> Bool {
        let ra = runs(a), rb = runs(b)
        for (x, y) in zip(ra, rb) where x != y {
            switch (x, y) {
            case let (.num(p), .num(q)): return p < q
            case let (.alpha(p), .alpha(q)): return p.count != q.count ? p.count < q.count : p < q
            case (.num, .alpha): return true
            case (.alpha, .num): return false
            }
        }
        return ra.count < rb.count
    }

    static func < (a: SceneTake, b: SceneTake) -> Bool {
        if a.scene != b.scene { return sceneLess(a.scene, b.scene) }
        // Same scene: unknown take last.
        switch (a.take, b.take) {
        case let (ta?, tb?): return ta < tb
        case (_?, nil): return true
        default: return false
        }
    }
}

enum SlateStatus: String, Codable, Hashable {
    case detected       // confident scene + take
    case needsReview    // partial, conflicting, or unreadable slate
    case noSlate        // nothing found at head or tail
    case roomTone       // a room-tone recording ("Room tone, 30 seconds…")
    case insert         // set by the user: an insert / cutaway belonging to a scene
}

/// An insert or cutaway the user has filed under a scene, with their own name
/// for it ("Laptop screen", "Phone buzzing").
struct InsertInfo: Codable, Hashable {
    var scene: String
    var name: String

    init(scene: String, name: String) {
        self.scene = scene.uppercased()
        self.name = name
    }

    var label: String { name.isEmpty ? "\(scene) Insert" : "\(scene) Insert — \(name)" }
}

/// Shot-size vocabulary. Projects start with these and can add their own.
enum ShotSize {
    static let defaults = ["EWS", "WS", "MWS", "MS", "MCU", "CU", "ECU", "OTS", "POV", "Two-Shot"]

    static func longName(_ abbr: String) -> String? {
        ["EWS": "Extreme wide", "WS": "Wide", "MWS": "Medium wide", "MS": "Medium",
         "MCU": "Medium close-up", "CU": "Close-up", "ECU": "Extreme close-up",
         "OTS": "Over the shoulder", "POV": "Point of view", "Two-Shot": "Two-shot"][abbr]
    }
}

/// Where a room-tone recording was made, so the editor can match it to scenes.
struct RoomToneInfo: Codable, Hashable {
    var location: String        // one of the project's locations, e.g. "Kitchen"
    var note: String?           // e.g. "Fridge unplugged, window shut"
}

/// Where a reading came from — shown as chips so the user knows why.
enum SlateEvidence: String, Codable, Hashable, CaseIterable {
    case slateImage     // read off the clapperboard
    case audioCallout   // heard in the spoken callout
    case tailSlate      // found at the end of the clip (backslate)
    case ai             // read by Claude

    var displayName: String {
        switch self {
        case .slateImage: return "Slate"
        case .audioCallout: return "Audio"
        case .tailSlate: return "Tail slate"
        case .ai: return "AI"
        }
    }

    var symbolName: String {
        switch self {
        case .slateImage: return "film"
        case .audioCallout: return "waveform"
        case .tailSlate: return "arrow.uturn.backward"
        case .ai: return "sparkles"
        }
    }
}

struct SlateInfo: Codable, Hashable {
    var status: SlateStatus
    var sceneTake: SceneTake?          // best guess (also set for needsReview when known)
    var visualReading: SlateReading?
    var audioReading: SlateReading?
    var evidence: Set<SlateEvidence>
    var transcript: String?            // speech heard in the callout window
    var slateSeen: Bool                // a slate-like board was visible
    var shotDescription: String?       // from Claude; names no-slate clips
    var apiChecked: Bool
    var confidence: Double
    var reviewNote: String?
    var speechUnavailable: Bool?       // on-device speech recognition couldn't run
    var clapTime: Double?              // seconds into the clip where the sticks closed
    var detectorVersion: Int?          // nil = the first release of the detector
    /// The reading before the shoot-level check adjusted it (see SceneRuns),
    /// so the check can be re-run cleanly.
    var preRun: PreRun?

    struct PreRun: Codable, Hashable {
        var status: SlateStatus
        var sceneTake: SceneTake?
        var reviewNote: String?
        var confidence: Double
    }

    /// Bump when on-device detection improves enough that older results
    /// should be re-read. 2 = clap-anchored, phrase-by-phrase audio;
    /// 3 = add-in scenes (1B2) and callouts outranking Claude.
    static let currentDetectorVersion = 3
    var fileFingerprint: String
    var analyzedAt: Date

    init(status: SlateStatus,
         sceneTake: SceneTake? = nil,
         visualReading: SlateReading? = nil,
         audioReading: SlateReading? = nil,
         evidence: Set<SlateEvidence> = [],
         transcript: String? = nil,
         slateSeen: Bool = false,
         shotDescription: String? = nil,
         apiChecked: Bool = false,
         confidence: Double = 0,
         reviewNote: String? = nil,
         speechUnavailable: Bool? = nil,
         fileFingerprint: String,
         analyzedAt: Date = Date()) {
        self.status = status
        self.sceneTake = sceneTake
        self.visualReading = visualReading
        self.audioReading = audioReading
        self.evidence = evidence
        self.transcript = transcript
        self.slateSeen = slateSeen
        self.shotDescription = shotDescription
        self.apiChecked = apiChecked
        self.confidence = confidence
        self.reviewNote = reviewNote
        self.speechUnavailable = speechUnavailable
        self.fileFingerprint = fileFingerprint
        self.analyzedAt = analyzedAt
    }
}

/// The user's decision about a clip's slate. Always wins over detection.
enum SlateOverride: Codable, Hashable {
    case sceneTake(SceneTake)
    case noSlate
    case roomTone(RoomToneInfo)
    case insert(InsertInfo)
}
