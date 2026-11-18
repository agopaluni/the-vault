//
//  SlateParsing.swift
//  The Vault
//
//  Pure text logic for slate reading — no Vision / Speech / AVFoundation, so it
//  can be unit-checked in isolation. Three pieces:
//
//   • SpokenSlateParser  — "scene one bravo, take three" → 1B T3
//   • OCRSlateParser     — recognized text boxes off a clapperboard → reading
//   • SlateCombiner      — merges picture + audio readings into a SlateInfo
//

import Foundation

// MARK: - Spoken / typed callouts

enum SpokenSlateParser {

    private static let sceneKeywords: Set<String> = ["scene", "scenes", "seen", "sean", "sc", "scn"]
    /// How the recognizer mishears "scene" in a fast callout. Relaxed mode only
    /// — "it seems to take one second" in dialogue must not become a slate.
    private static let relaxedSceneKeywords: Set<String> = ["seem", "seems", "same", "sing", "seene"]
    private static let takeKeywords: Set<String> = ["take", "takes", "tk", "t"]
    private static let tailPhrases = ["tail slate", "tail sticks", "end board", "end slate", "tail board"]

    private static let units: [String: Int] = [
        "zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6,
        "seven": 7, "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12,
        "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16,
        "seventeen": 17, "eighteen": 18, "nineteen": 19
    ]
    /// Number sound-alikes, trusted only in a callout ("seem TO take one").
    private static let relaxedUnits: [String: Int] = [
        "to": 2, "too": 2, "won": 1, "for": 4, "fore": 4, "ate": 8, "tree": 3
    ]
    private static let tens: [String: Int] = [
        "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50,
        "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90
    ]

    /// NATO alphabet plus the older/common words 2nd ACs use, and how speech
    /// recognition tends to spell single letters.
    private static let letterWords: [String: String] = [
        "alpha": "A", "alfa": "A", "apple": "A", "able": "A", "ay": "A",
        "bravo": "B", "baker": "B", "boy": "B", "bee": "B",
        "charlie": "C", "cee": "C",
        "delta": "D", "dog": "D", "dee": "D",
        "echo": "E", "easy": "E",
        "foxtrot": "F", "fox": "F", "frank": "F",
        "golf": "G", "george": "G",
        "hotel": "H", "how": "H",
        "india": "I", "item": "I",
        "juliet": "J", "juliett": "J", "jig": "J",
        "kilo": "K", "king": "K",
        "lima": "L", "love": "L",
        "mike": "M",
        "november": "N", "nan": "N",
        "oscar": "O", "oboe": "O",
        "papa": "P", "peter": "P",
        "quebec": "Q", "queen": "Q",
        "romeo": "R", "roger": "R",
        "sierra": "S", "sugar": "S",
        "tango": "T", "tare": "T",
        "uniform": "U", "uncle": "U",
        "victor": "V",
        "whiskey": "W", "william": "W",
        "xray": "X",
        "yankee": "Y", "yoke": "Y",
        "zulu": "Z", "zebra": "Z"
    ]
    /// Plainly spoken letters as the recognizer spells them ("see" = C).
    private static let relaxedLetterWords: [String: String] = [
        "see": "C", "sea": "C", "be": "B", "eh": "A", "jay": "J", "kay": "K", "okay": "K",
        "el": "L", "em": "M", "en": "N", "pee": "P", "cue": "Q", "queue": "Q", "are": "R",
        "es": "S", "tea": "T", "tee": "T", "vee": "V", "why": "Y", "zee": "Z", "zed": "Z",
        "gee": "G", "aitch": "H", "ex": "X"
    ]

    /// Parse a transcript (or typed text like "1B T1") into a reading.
    /// `relaxed` is for audio known to be a slate callout (just before the
    /// clap): it accepts sound-alikes ("seem to see one" = scene 2C, take 1)
    /// and a bare "1 K 1". Returns an empty reading when nothing slate-like is found.
    static func parse(_ text: String, relaxed: Bool = false) -> SlateReading {
        let tokens = tokenize(text)
        guard !tokens.isEmpty else { return SlateReading() }
        let isScene = { (t: String) in sceneKeywords.contains(t) || (relaxed && relaxedSceneKeywords.contains(t)) }

        // 1) "scene <n> [letters] … take <n>"  (relaxed: "take" may be missing).
        var letterOnlyTake: Int?
        for i in tokens.indices where isScene(tokens[i]) {
            guard let (n, next) = number(in: tokens, at: i + 1, relaxed: relaxed) else {
                // Relaxed: "scene A, take one" — the number was swallowed.
                if relaxed, i + 1 < tokens.count, letter(tokens[i + 1], relaxed: true) != nil,
                   let t = takeAfter(tokens, from: i + 2, relaxed: true) { letterOnlyTake = t }
                continue
            }
            var scene = String(n)
            var k = next
            var letters = 0
            while k < tokens.count, letters < 2,
                  !takeKeywords.contains(tokens[k]), let l = letter(tokens[k], relaxed: relaxed) {
                scene += l; k += 1; letters += 1
            }
            // Add-in scenes: "one B two, take one" = scene 1B2 (only when a take
            // follows, so "one B two" alone still reads as 1B, take 2).
            if letters > 0, let (sub, nk) = number(in: tokens, at: k, relaxed: false),
               nk < tokens.count, takeKeywords.contains(tokens[nk]) {
                scene += String(sub); k = nk
            }
            var take = takeAfter(tokens, from: k, relaxed: relaxed)
            if take == nil, relaxed { take = number(in: tokens, at: k, relaxed: true)?.value }
            return SlateReading(scene: scene, take: take)
        }

        // 2) "<n> [letters] take <n>" with no scene keyword ("one bravo take three").
        var takeOnly: Int?
        for m in tokens.indices where takeKeywords.contains(tokens[m]) {
            guard let t = number(in: tokens, at: m + 1, relaxed: relaxed)?.value else { continue }
            var b = m - 1
            // Add-in sub-number: "1B2 T1" → the "2" belongs to the scene.
            var sub = ""
            if b >= 1, let n = Int(tokens[b]) ?? units[tokens[b]],
               Int(tokens[b - 1]) == nil, letter(tokens[b - 1], relaxed: relaxed) != nil {
                sub = String(n); b -= 1
            }
            var letters: [String] = []
            while b >= 0, letters.count < 2, Int(tokens[b]) == nil, units[tokens[b]] == nil,
                  let l = letter(tokens[b], relaxed: relaxed) {
                letters.insert(l, at: 0); b -= 1
            }
            if b >= 0, let n = number(endingAt: tokens, index: b, relaxed: relaxed) {
                return SlateReading(scene: String(n) + letters.joined() + sub, take: t)
            }
            if takeOnly == nil { takeOnly = t }
        }

        // 3) Relaxed: "<n> <letter(s)> <n>" with no keywords at all ("one K one").
        if relaxed {
            for i in tokens.indices {
                guard let (n, next) = number(in: tokens, at: i, relaxed: false) else { continue }
                var k = next
                var letters = ""
                while k < tokens.count, letters.count < 2, let l = letter(tokens[k], relaxed: true) {
                    letters += l; k += 1
                }
                if !letters.isEmpty, let t = number(in: tokens, at: k, relaxed: true)?.value {
                    return SlateReading(scene: String(n) + letters, take: t)
                }
            }
        }
        // A bare "take two" — the combiner decides whether it's trustworthy.
        return SlateReading(scene: nil, take: takeOnly ?? letterOnlyTake)
    }

    /// "take <n>" within the next few tokens.
    private static func takeAfter(_ tokens: [String], from k: Int, relaxed: Bool) -> Int? {
        guard k < tokens.count else { return nil }
        for m in k..<min(k + 4, tokens.count) where takeKeywords.contains(tokens[m]) {
            return number(in: tokens, at: m + 1, relaxed: relaxed)?.value
        }
        return nil
    }

    /// "Room tone, thirty seconds, everybody hold." The phrase is distinctive
    /// enough to trust anywhere in the clip.
    static func mentionsRoomTone(_ text: String) -> Bool {
        let t = tokenize(text)
        for i in t.indices.dropLast() where t[i] == "room" && ["tone", "tones", "town", "toan"].contains(t[i + 1]) {
            return true
        }
        return t.contains("roomtone")
    }

    static func mentionsTailSlate(_ text: String) -> Bool {
        let lower = text.lowercased()
        return tailPhrases.contains { lower.contains($0) }
    }

    /// Lowercase, strip punctuation, and split letter/digit runs ("1b" → "1","b").
    static func tokenize(_ text: String) -> [String] {
        let cleaned = text.lowercased()
            .replacingOccurrences(of: "x-ray", with: "xray")
            .replacingOccurrences(of: "'", with: "")
            .replacingOccurrences(of: "’", with: "")
        var tokens: [String] = []
        for raw in cleaned.split(whereSeparator: { !$0.isLetter && !$0.isNumber }) {
            var current = ""
            var currentIsDigit: Bool?
            for ch in raw {
                let isDigit = ch.isNumber
                if let c = currentIsDigit, c != isDigit {
                    tokens.append(current); current = ""
                }
                current.append(ch); currentIsDigit = isDigit
            }
            if !current.isEmpty { tokens.append(current) }
        }
        return tokens
    }

    static func letter(_ token: String, relaxed: Bool = false) -> String? {
        if let l = letterWords[token] { return l }
        if relaxed, let l = relaxedLetterWords[token] { return l }
        if token.count == 1, let c = token.first, c.isLetter, c.isASCII { return token.uppercased() }
        return nil
    }

    private static func unit(_ t: String, relaxed: Bool) -> Int? {
        units[t] ?? (relaxed ? relaxedUnits[t] : nil)
    }

    /// Number starting at `index` ("twenty one" consumes two tokens).
    static func number(in tokens: [String], at index: Int, relaxed: Bool = false) -> (value: Int, next: Int)? {
        guard index >= 0, index < tokens.count else { return nil }
        let t = tokens[index]
        if let n = Int(t) { return (n, index + 1) }
        if let u = unit(t, relaxed: relaxed) { return (u, index + 1) }
        if let tn = tens[t] {
            if index + 1 < tokens.count, let u = units[tokens[index + 1]], (1...9).contains(u) {
                return (tn + u, index + 2)
            }
            return (tn, index + 1)
        }
        return nil
    }

    /// Number whose last token is at `index` (reads "twenty one" backwards).
    static func number(endingAt tokens: [String], index: Int, relaxed: Bool = false) -> Int? {
        guard index >= 0, index < tokens.count else { return nil }
        let t = tokens[index]
        if let n = Int(t) { return n }
        if let u = unit(t, relaxed: relaxed) {
            if (1...9).contains(u), index > 0, let tn = tens[tokens[index - 1]] { return tn + u }
            return u
        }
        return tens[t]
    }
}

// MARK: - OCR text off a clapperboard

/// One recognized text box. Coordinates are normalized 0…1 with Vision's
/// bottom-left origin (y grows upward).
struct OCRTextBox: Hashable {
    var text: String
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    var maxX: Double { x + width }
    var maxY: Double { y + height }
    var midX: Double { x + width / 2 }
    var midY: Double { y + height / 2 }
}

enum OCRSlateParser {

    struct Result: Hashable {
        var reading: SlateReading
        var slateSeen: Bool
        var roomTone = false     // "ROOM TONE" / "R.T." written on the slate
    }

    /// Words printed on a clapperboard. A real slate shows several of them,
    /// each as its own short label — not inside a sentence (a screenplay on a
    /// laptop in an insert shot says "take" and "camera" too).
    private static let slateLabels: Set<String> = ["SCENE", "SC", "SCN", "TAKE", "TK", "ROLL", "PROD",
                                                  "PRODUCTION", "DIRECTOR", "DIR", "CAMERA", "CAM",
                                                  "CAMERAMAN", "DOP", "DP", "SOUND", "DATE", "FPS"]
    private static let maxLabelWords = 4

    private static let sceneInline = try! NSRegularExpression(
        pattern: #"\bSC(?:ENE|N)?[\s.:#\-]*([0-9]{1,4}(?:[A-Z]{1,3}[0-9]{0,2}){0,2})\b"#)
    private static let takeInline = try! NSRegularExpression(
        pattern: #"\bT(?:AKE|K)[\s.:#\-]*([0-9]{1,3})\b"#)

    static func parse(_ boxes: [OCRTextBox]) -> Result {
        let upper = boxes.map { b -> OCRTextBox in
            var c = b; c.text = b.text.uppercased(); return c
        }
        let seen = slateSeen(upper)
        var scene: String?
        var take: Int?

        // 1) Inline "SCENE 12A" / "TAKE 3" inside one short box.
        for b in upper where wordCount(b.text) <= maxLabelWords {
            if scene == nil, let s = firstMatch(sceneInline, in: b.text) { scene = s }
            if take == nil, let t = firstMatch(takeInline, in: b.text), let n = Int(t), n > 0 { take = n }
        }

        // 2) A "SCENE" / "TAKE" label with its handwritten value below or beside it.
        if scene == nil, let label = upper.first(where: { isLabel($0.text, ["SCENE", "SC", "SCN"]) }) {
            scene = neighbourValue(of: label, in: upper, matching: sceneValue)
        }
        if take == nil, let label = upper.first(where: { isLabel($0.text, ["TAKE", "TK"]) }) {
            if let t = neighbourValue(of: label, in: upper, matching: takeValue), let n = Int(t), n > 0 {
                take = n
            }
        }
        let compact = upper.map { $0.text.filter { $0.isLetter } }
        let roomTone = compact.contains { $0.contains("ROOMTONE") || $0 == "RMTONE" }
            || (seen && compact.contains("RT"))
        return Result(reading: SlateReading(scene: scene, take: take), slateSeen: seen || roomTone,
                      roomTone: roomTone)
    }

    /// At least two distinct slate labels, each leading a short box.
    static func slateSeen(_ boxes: [OCRTextBox]) -> Bool {
        var found = Set<String>()
        for b in boxes where wordCount(b.text) <= maxLabelWords {
            guard let first = b.text.split(whereSeparator: { !$0.isLetter }).first else { continue }
            let word = String(first)
            if slateLabels.contains(word) { found.insert(word) }
        }
        return found.count >= 2
    }

    private static func wordCount(_ text: String) -> Int {
        text.split(whereSeparator: { $0.isWhitespace }).count
    }

    private static func isLabel(_ text: String, _ labels: [String]) -> Bool {
        let letters = text.filter { $0.isLetter }
        return labels.contains(letters)
    }

    private static func firstMatch(_ re: NSRegularExpression, in text: String) -> String? {
        let range = NSRange(text.startIndex..., in: text)
        guard let m = re.firstMatch(in: text, range: range), m.numberOfRanges > 1,
              let r = Range(m.range(at: 1), in: text) else { return nil }
        return String(text[r])
    }

    /// Clean a handwritten scene value: "IO" stays unreadable, "1O" → "10".
    static func sceneValue(_ raw: String) -> String? {
        let compact = raw.filter { !$0.isWhitespace }
        let prefix = compact.prefix { "0123456789OIL".contains($0) }
        guard prefix.contains(where: { $0.isNumber }) else { return nil }
        let digits = prefix.replacingOccurrences(of: "O", with: "0")
            .replacingOccurrences(of: "I", with: "1")
            .replacingOccurrences(of: "L", with: "1")
        let suffix = compact.dropFirst(prefix.count)
        return SceneTake.normalizedScene(digits + suffix)
    }

    static func takeValue(_ raw: String) -> String? {
        let compact = raw.filter { !$0.isWhitespace }
            .replacingOccurrences(of: "O", with: "0")
        guard compact.range(of: #"^[0-9]{1,3}$"#, options: .regularExpression) != nil else { return nil }
        return compact
    }

    /// Nearest box below the label (horizontally overlapping) or to its right
    /// (vertically overlapping) whose text passes `matching`.
    private static func neighbourValue(of label: OCRTextBox, in boxes: [OCRTextBox],
                                       matching: (String) -> String?) -> String? {
        var best: (value: String, distance: Double)?
        let slackX = max(label.width, 0.05)
        for b in boxes where b != label {
            guard let value = matching(b.text) else { continue }
            var distance: Double?
            // Below: Vision's y grows upward, so "below" means smaller y.
            if b.maxY <= label.midY,
               b.midX >= label.x - slackX, b.midX <= label.maxX + slackX {
                let d = label.y - b.maxY
                if d < 0.4 { distance = max(0, d) }
            }
            // Right of the label on the same line.
            if b.x >= label.maxX - 0.01,
               abs(b.midY - label.midY) <= max(label.height, b.height) {
                let d = b.x - label.maxX
                if d < 0.25 { distance = min(distance ?? .infinity, max(0, d)) }
            }
            if let d = distance, d < (best?.distance ?? .infinity) { best = (value, d) }
        }
        return best?.value
    }

    /// Majority vote across several frames' readings.
    static func vote(_ readings: [SlateReading]) -> SlateReading {
        func mode<T: Hashable>(_ values: [T]) -> T? {
            var counts: [T: Int] = [:]
            var order: [T] = []
            for v in values {
                if counts[v] == nil { order.append(v) }
                counts[v, default: 0] += 1
            }
            return order.max { counts[$0]! < counts[$1]! }
        }
        return SlateReading(scene: mode(readings.compactMap(\.scene)),
                            take: mode(readings.compactMap(\.take)))
    }
}

// MARK: - Combining picture + audio

enum SlateCombiner {

    static func combine(visual: SlateReading?,
                        audio: SlateReading?,
                        slateSeen: Bool,
                        tailSlate: Bool,
                        transcript: String?,
                        speechUnavailable: Bool = false,
                        roomTone: Bool = false,
                        fingerprint: String) -> SlateInfo {
        let v = sanitize(visual ?? SlateReading())
        var a = sanitize(audio ?? SlateReading())

        // A bare spoken "take two" with no scene anywhere and no slate in shot is
        // almost always dialogue ("I'll take two"), not a callout.
        if a.scene == nil, v.scene == nil, !slateSeen { a.take = nil }

        var evidence: Set<SlateEvidence> = []
        if !v.isEmpty { evidence.insert(.slateImage) }
        if !a.isEmpty { evidence.insert(.audioCallout) }
        if tailSlate, !(v.isEmpty && a.isEmpty) { evidence.insert(.tailSlate) }

        let sceneMerge = mergeScenes(visual: v.scene, audio: a.scene)
        let sceneConflict = sceneMerge.conflict
        let takeConflict = v.take != nil && a.take != nil && v.take != a.take
        let scene = sceneMerge.scene
        // Audio wins take ties: a blurry slate is the common failure, a clear callout isn't.
        let take = a.take ?? v.take
        let best = scene.map { SceneTake(scene: $0, take: take) }

        var info = SlateInfo(status: .noSlate,
                             sceneTake: best,
                             visualReading: v.isEmpty ? nil : v,
                             audioReading: a.isEmpty ? nil : a,
                             evidence: evidence,
                             transcript: transcript,
                             slateSeen: slateSeen,
                             speechUnavailable: speechUnavailable ? true : nil,
                             fileFingerprint: fingerprint)

        if roomTone {
            // A room-tone recording: no scene/take to resolve (any scene on the
            // board is kept as a reference). The user adds the location.
            info.status = .roomTone
            info.confidence = 0.9
        } else if scene == nil && take == nil {
            if slateSeen {
                info.status = .needsReview
                info.reviewNote = "Slate visible but unreadable"
                info.confidence = 0.3
            } else {
                info.status = .noSlate
                info.confidence = 0.6
            }
        } else if sceneConflict || takeConflict {
            info.status = .needsReview
            info.reviewNote = "Slate reads \(v.label), audio says \(a.label)"
            info.confidence = 0.4
        } else if scene != nil, take != nil {
            info.status = .detected
            if v.isComplete && a.isComplete { info.confidence = sceneMerge.exact ? 0.95 : 0.9 }
            else if v.isComplete && a.isEmpty { info.confidence = 0.7 }
            else if a.isComplete && v.isEmpty { info.confidence = 0.75 }
            else if v.isComplete || a.isComplete { info.confidence = 0.85 }   // the other source agrees
            else { info.confidence = 0.65 }   // scene from one source, take from the other
            if tailSlate { info.confidence -= 0.05 }
        } else {
            info.status = .needsReview
            info.reviewNote = scene == nil ? "Scene not found" : "Take not found"
            info.confidence = 0.35
        }
        return info
    }

    /// Merge the scene from picture and audio. A callout often loses the letter
    /// ("scene one, take two" for slate 1D), and that's agreement, not a
    /// conflict: keep the version with the letter.
    static func mergeScenes(visual v: String?, audio a: String?)
        -> (scene: String?, conflict: Bool, exact: Bool) {
        switch (v, a) {
        case (nil, nil): return (nil, false, true)
        case let (v?, nil): return (v, false, true)
        case let (nil, a?): return (a, false, true)
        case let (v?, a?):
            if v == a { return (v, false, true) }
            if sceneExtends(v, a) || sceneExtends(a, v) { return (v.count >= a.count ? v : a, false, false) }
            return (a, true, false)
        }
    }

    /// `long` is `short` plus more detail at a letter/number boundary:
    /// "1" → "1E", "1B" → "1B2", "12" → "12A" (but not "1" → "12").
    static func sceneExtends(_ short: String, _ long: String) -> Bool {
        guard long.count > short.count, long.hasPrefix(short), let last = short.last else { return false }
        let next = long[long.index(long.startIndex, offsetBy: short.count)]
        return last.isNumber != next.isNumber
    }

    /// Drop implausible values (take 0, a 5-digit scene) before combining.
    private static func sanitize(_ r: SlateReading) -> SlateReading {
        var r = r
        if let t = r.take, !(1...999).contains(t) { r.take = nil }
        if let s = r.scene {
            let upper = s.uppercased()
            r.scene = SceneTake.normalizedScene(upper)
        }
        return r
    }
}
