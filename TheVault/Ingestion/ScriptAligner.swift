//
//  ScriptAligner.swift
//  The Vault
//
//  Lines the footage up against the script and suggests a structure — free,
//  on this Mac, with plain rules (Claude can refine it afterwards):
//
//   1. Each setup's transcript is matched against the script's dialogue to find
//      which lines it covers. That works even when the slate is wrong or
//      missing and whatever the shot list said would be shot.
//   2. Scenes go in script order. In each scene the widest setup opens, then
//      singles alternate on speaker changes ("Convo" groups) wherever two or
//      more setups cover the same lines.
//   3. Setups with no dialogue (inserts, POVs, cutaways) are placed by the
//      shot list's cue / description, their own name, or the setup letters
//      around them (setups are usually lettered in script order).
//
//  Pure: no store, no UI, so it can be tested against real scripts.
//

import Foundation

/// One camera setup — every take of "1B" — with what's known about it.
struct FilmSetup: Hashable {
    enum Kind: String, Hashable { case take, insert, noSlate }

    var code: String             // "1B", "1B2", "1 INS Laptop screen", "NS C2530"
    var kind: Kind
    var slateScene: String?      // the slate's scene ("1B"), or an insert's scene ("1")
    var label: String            // "1B", "1 Insert — Laptop screen", "No Slate — C2530"
    var takeCount: Int
    var shotSize: String?        // tagged by the user
    var name: String?            // insert name / no-slate shot description
    var shotList: ShotListEntry?
    var reading: FootageReading?
    var seconds: Double
}

struct SetupPlacement: Hashable {
    var code: String
    var scene: String?            // script scene number
    var lines: [Int]              // script line indices it was heard saying
    var range: ClosedRange<Int>?  // first…last covered line index
    var via: Via
    var warning: String?

    enum Via: String, Hashable { case dialogue, shotListCue, description, letterOrder, slateOnly, none }
}

enum ScriptAligner {

    // MARK: Text matching

    private static let stopwords: Set<String> = [
        "the", "a", "an", "and", "or", "but", "to", "of", "in", "on", "at", "for", "is", "it", "its", "be",
        "was", "are", "am", "im", "i", "me", "my", "you", "your", "we", "us", "he", "she", "him", "her",
        "they", "them", "that", "this", "with", "so", "just", "do", "not", "no", "yes", "yeah", "would", "will",
        "would", "does", "did", "there", "here", "then", "than", "about", "from", "want",
        "oh", "uh", "um", "mm", "like", "what", "if", "as", "can", "have", "has", "had", "know", "all"]

    /// Words for matching script to speech: contractions expanded ("dinner's" →
    /// "dinner is"), light stemming ("thanks" ≈ "thank"), numbers kept.
    static func tokens(_ s: String) -> [String] {
        var t = " " + s.lowercased().replacingOccurrences(of: "’", with: "'") + " "
        for (a, b) in [("n't", " not"), ("'re", " are"), ("'m", " am"), ("'ll", " will"), ("'ve", " have"),
                       ("'d", " would"), ("'s", " is"), ("gonna", "going to"), ("wanna", "want to")] {
            t = t.replacingOccurrences(of: a, with: b)
        }
        return t.replacingOccurrences(of: "'", with: "")
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .map(stem)
    }

    static func stem(_ w: String) -> String {
        guard w.count > 4 else { return w.count > 3 && w.hasSuffix("s") && !w.hasSuffix("ss") ? String(w.dropLast()) : w }
        for suffix in ["ing", "ed", "es", "s"] where w.hasSuffix(suffix) && w.count - suffix.count >= 3 {
            if suffix == "s" && w.hasSuffix("ss") { break }
            return String(w.dropLast(suffix.count))
        }
        return w
    }

    static func contentTokens(_ s: String) -> [String] {
        let all = tokens(s)
        let content = all.filter { $0.count >= 2 && !stopwords.contains($0) }
        return content.count >= 2 ? content : all
    }

    /// How much of `line` was heard in `heard` (0…1).
    static func overlap(line: String, heard: Set<String>) -> (score: Double, matched: Int) {
        let words = contentTokens(line)
        guard !words.isEmpty else { return (0, 0) }
        let matched = words.filter { heard.contains($0) }.count
        return (Double(matched) / Double(words.count), matched)
    }

    // MARK: Scenes

    /// "1B2" → "1"; "A12C" → "A12"; an exact script scene ("12A") wins.
    static func baseScene(_ code: String, scriptScenes: Set<String>) -> String? {
        let c = code.uppercased()
        if scriptScenes.contains(c) { return c }
        guard let m = c.range(of: #"^[A-Z]?\d+"#, options: .regularExpression) else { return nil }
        return String(c[m])
    }

    /// Setup letter for ordering: "1B2" → "B2"; inserts sort after their scene's takes.
    static func letterKey(_ setup: FilmSetup, base: String) -> String {
        guard let s = setup.slateScene?.uppercased(), s.hasPrefix(base) else { return "~" + setup.code }
        let rest = String(s.dropFirst(base.count))
        return rest.isEmpty ? "~" + setup.code : rest
    }

    // MARK: 1 — Placement

    static func place(_ setups: [FilmSetup], script: ScriptBreakdown?) -> [String: SetupPlacement] {
        var out: [String: SetupPlacement] = [:]
        let sceneNumbers = Set(script?.scenes.map { $0.number.uppercased() } ?? [])
        let dialogue = script?.allLines.filter { $0.line.isDialogue } ?? []
        // Dialogue position, so a stretch of action between two speeches isn't a "gap".
        let ordinals = Dictionary(uniqueKeysWithValues: dialogue.enumerated().map { ($1.line.index, $0) })

        for setup in setups {
            let slateBase = setup.slateScene.flatMap { baseScene($0, scriptScenes: sceneNumbers) }
            var p = SetupPlacement(code: setup.code, scene: slateBase, lines: [], range: nil,
                                   via: slateBase == nil ? .none : .slateOnly)
            guard let script else { out[setup.code] = p; continue }

            // a) What was actually said.
            if let reading = setup.reading, !reading.segments.isEmpty {
                let heard = Set(tokens(reading.transcript))
                var bySceneHits: [String: [Int]] = [:]
                for (scene, line) in dialogue {
                    let o = overlap(line: line.text, heard: heard)
                    let words = contentTokens(line.text).count
                    // Long speeches get paraphrased on the day: enough of their words is enough.
                    let hit = words >= 8 ? (o.matched >= 4 && o.score >= 0.35)
                        : words >= 3 ? (o.score >= 0.6 && o.matched >= 2)
                        : (o.score >= 1 && words >= 2)
                    if hit { bySceneHits[scene.number, default: []].append(line.index) }
                }
                // The slate's own scene first (repeated phrases recur across scenes).
                let own = slateBase.flatMap { bySceneHits[$0] } ?? []
                let best = bySceneHits.max { $0.value.count < $1.value.count }
                // The slate gets the benefit of the doubt: actors improvise, and
                // common phrases recur. Only clearly stronger evidence moves a setup.
                if !own.isEmpty, (best?.value.count ?? 0) < own.count * 2 + 2 {
                    p.lines = densest(own, ordinals: ordinals)
                    p.via = .dialogue
                } else if let best, best.value.count >= (slateBase == nil ? 2 : 4) {
                    // Clearly another scene's dialogue (or no slate): place it there.
                    p.lines = densest(best.value, ordinals: ordinals)
                    p.via = .dialogue
                    if let slateBase, slateBase != best.key {
                        p.warning = "Slated \(setup.slateScene ?? "") but its dialogue is from scene \(best.key) — check the slate"
                    }
                    p.scene = best.key
                }
                if !p.lines.isEmpty { p.range = p.lines.first!...p.lines.last! }
            }

            // b) The shot list's line cue ("'Did you just…' to 'I'm Kat.'").
            if p.range == nil, let cue = setup.shotList?.cue {
                let quotes = quoted(cue)
                let candidates = dialogue.filter { p.scene == nil || $0.scene.number == p.scene }
                let hits = quotes.compactMap { q -> Int? in
                    let heard = Set(tokens(q))
                    return candidates.map { ($0.line.index, overlap(line: $0.line.text, heard: heard).score) }
                        .filter { $0.1 >= 0.5 }.max { $0.1 < $1.1 }?.0
                }
                if let a = hits.min(), let b = hits.max() {
                    p.range = a...b
                    p.lines = Array(Set(hits)).sorted()
                    p.via = .shotListCue
                    if p.scene == nil { p.scene = script.allLines.first { $0.line.index == a }?.scene.number }
                }
            }

            // c) No dialogue (or an insert): match its name / description to the
            //    script — words that are rare in the scene count most ("laptop").
            if p.range == nil || setup.kind == .insert {
                let text = [setup.name, setup.shotList?.description, setup.shotList?.cue].compactMap { $0 }.joined(separator: " ")
                let words = Set(contentTokens(text))
                // Inserts and cutaways show action, so action lines are matched first.
                let inScene = script.allLines.filter { p.scene == nil || $0.scene.number == p.scene }
                let action = inScene.filter { !$0.line.isDialogue }
                let lines = action.isEmpty ? inScene : action
                let lineWords = lines.map { Set(contentTokens($0.line.text)) }
                var freq: [String: Int] = [:]
                for w in lineWords { for t in w { freq[t, default: 0] += 1 } }
                let scored: [(Int, String, Double)] = zip(lines, lineWords).map { entry, lw in
                    let shared = lw.intersection(words)
                    return (entry.line.index, entry.scene.number, shared.reduce(0.0) { $0 + ((freq[$1] ?? 9) <= 2 ? 1.5 : 1) })
                }
                if !words.isEmpty, let best = scored.max(by: { $0.2 < $1.2 }), best.2 >= 1.5,
                   scored.filter({ $0.2 == best.2 }).count == 1, p.via != .dialogue || setup.kind == .insert {
                    // An insert's own audio ("Dinner is ready") still anchors it when the words don't.
                    if p.via != .dialogue || best.2 >= 3 {
                        p.range = best.0...best.0
                        p.via = .description
                        if p.scene == nil { p.scene = best.1 }
                    }
                }
            }
            out[setup.code] = p
        }
        return out
    }

    /// The tightest run of covered lines (drops a stray match far from the rest),
    /// measured in speeches, not script lines.
    static func densest(_ lines: [Int], ordinals: [Int: Int] = [:]) -> [Int] {
        let sorted = Array(Set(lines)).sorted()
        guard sorted.count > 2 else { return sorted }
        func pos(_ l: Int) -> Int { ordinals[l] ?? l }
        var runs: [[Int]] = [[sorted[0]]]
        for l in sorted.dropFirst() {
            if pos(l) - pos(runs[runs.count - 1].last!) <= 4 { runs[runs.count - 1].append(l) } else { runs.append([l]) }
        }
        return runs.max { $0.count < $1.count } ?? sorted
    }

    /// Text inside quotes: "'A' to 'B'" → ["A", "B"].
    static func quoted(_ s: String) -> [String] {
        let re = try! NSRegularExpression(pattern: #"['‘“"]([^'’”"]{3,})['’”"]"#)
        let ns = s as NSString
        let found = re.matches(in: s, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range(at: 1)) }
        return found.isEmpty ? [s] : found
    }

    // MARK: Shot list vs. what was shot

    /// The shot list is a plan, and shoots drift: setup codes get re-lettered,
    /// planned inserts become dialogue setups. Where a setup's own dialogue
    /// contradicts its shot-list entry, use the entry whose line cue matches
    /// what it was heard saying — or none. Setups with no entry get the same search.
    static func reconcile(_ setups: [FilmSetup], shotList: ShotList?, script: ScriptBreakdown?)
        -> (setups: [FilmSetup], notes: [String]) {
        guard let script, let shotList, !shotList.entries.isEmpty else { return (setups, []) }
        let heardOnly = place(setups.map { var s = $0; s.shotList = nil; return s }, script: script)
        let dialogue = script.allLines.filter { $0.line.isDialogue }
        func cueLines(_ e: ShotListEntry) -> [Int] {
            guard let cue = e.cue, cue.contains("'") || cue.contains("‘") || cue.contains("\"") || cue.contains("“") else { return [] }
            let first = quoted(cue).first, last = quoted(cue).last
            var out: [Int] = []
            for q in [first, last].compactMap({ $0 }) {
                let heard = Set(tokens(q))
                if let best = dialogue.map({ ($0.line.index, overlap(line: $0.line.text, heard: heard).score) })
                    .filter({ $0.1 >= 0.6 }).max(by: { $0.1 < $1.1 }) { out.append(best.0) }
            }
            guard let a = out.min(), let b = out.max() else { return [] }
            return Array(a...b)
        }
        let entryLines = Dictionary(uniqueKeysWithValues: shotList.entries.map { ($0.code, cueLines($0)) })
        var notes: [String] = []
        var out = setups
        for i in out.indices {
            guard out[i].kind == .take, let p = heardOnly[out[i].code], p.via == .dialogue, let r = p.range else { continue }
            let near = { (l: Int) in r.contains(l) || abs(l - r.lowerBound) <= 2 || abs(l - r.upperBound) <= 2 }
            if let e = out[i].shotList {
                let insertish = (e.size ?? "").uppercased().contains("INSERT")
                let lines = entryLines[e.code] ?? []
                let fits = !(insertish && p.lines.count >= 2) && (lines.isEmpty || lines.contains(where: near))
                if fits { continue }
            }
            // The entry in the same scene whose cue best matches this setup's lines
            // (overlap ÷ union, so an entry spanning the whole scene doesn't always win).
            let sceneLines = Set(script.scenes.first { $0.number == p.scene }?.lines.map(\.index) ?? [])
            let mine = Set(r)
            let best = shotList.entries
                .filter { !($0.size ?? "").uppercased().contains("INSERT") }
                .compactMap { e -> (ShotListEntry, Double)? in
                    let lines = Set(entryLines[e.code] ?? [])
                    guard !lines.isEmpty, lines.isSubset(of: sceneLines) else { return nil }
                    let j = Double(lines.intersection(mine).count) / Double(lines.union(mine).count)
                    return j >= 0.3 ? (e, j) : nil
                }
                .max { $0.1 < $1.1 }?.0
            let was = out[i].shotList?.code
            out[i].shotList = best
            if let was, was != best?.code {
                notes.append(best.map { "\(out[i].code) didn't match shot list \(was); its dialogue matches shot list \($0.code)" }
                             ?? "\(out[i].code) didn't match its shot-list entry, so that entry was ignored")
            }
        }
        return (out, notes)
    }

    // MARK: Framing

    /// 0 = widest … 6 = tightest. Tagged size wins, then the shot list, then faces.
    /// For a move ("WS to MS"), `widest` reads its widest point (choosing an
    /// opener); otherwise where it lands (is it a single?).
    static func tightness(_ s: FilmSetup, widest: Bool = false) -> Double {
        if s.kind == .insert { return 6 }
        for text in [s.shotSize, s.shotList?.size].compactMap({ $0?.uppercased() }) {
            if let r = rank(text, widest: widest) { return r }
        }
        if let r = s.reading {
            guard let h = r.faceHeight, r.faceCount > 0 else { return 1.5 }
            if r.faceCount >= 2 && h < 0.17 { return 2.5 }
            switch h {
            case 0.45...: return 6
            case 0.28..<0.45: return 5
            case 0.17..<0.28: return 4
            case 0.09..<0.17: return 3
            case 0.05..<0.09: return 2
            default: return 1
            }
        }
        return 3
    }

    /// "WS to MS" / "CU Jai to WS reveal" (a move): the widest size it reaches.
    private static func rank(_ t: String, widest: Bool) -> Double? {
        if t.range(of: #"\bINSERT\b"#, options: .regularExpression) != nil { return 6 }
        // "MCU" before "CU", "MWS" before "WS"; each found size masks its text.
        var text = t
        var found: [(at: Int, rank: Double)] = []
        let table: [(String, Double)] = [("INSERT", 6), ("ECU", 6), ("MCU", 4), ("CU", 5), ("OTS", 4), ("POV", 4.5),
                                         ("TWO-SHOT", 2.5), ("TWO SHOT", 2.5), ("2-SHOT", 2.5), ("MWS", 2), ("EWS", 0),
                                         ("WS", 1), ("WIDE", 1), ("MS", 3), ("MEDIUM", 3), ("SINGLE", 4)]
        for (k, v) in table {
            let pattern = "\\b\(NSRegularExpression.escapedPattern(for: k))\\b"
            while let r = text.range(of: pattern, options: .regularExpression) {
                found.append((text.distance(from: text.startIndex, to: r.lowerBound), v))
                text.replaceSubrange(r, with: String(repeating: " ", count: text.distance(from: r.lowerBound, to: r.upperBound)))
            }
        }
        guard !found.isEmpty else { return nil }
        return widest ? found.map(\.rank).min() : found.max { $0.at < $1.at }!.rank
    }

    static func isSingle(_ s: FilmSetup) -> Bool { s.kind != .insert && tightness(s) >= 4 && tightness(s) < 6 }

    /// Who a single is on, from the shot list or tags ("MCU Kat (OTS Jai)" → KAT).
    static func subject(_ s: FilmSetup, characters: [String]) -> String? {
        let text = [s.shotList?.size, s.shotList?.description, s.shotSize, s.name].compactMap { $0 }.joined(separator: " ")
        let up = text.uppercased()
        var best: (String, String.Index)?
        for c in characters {
            for r in ranges(of: c, in: up) {
                // "OTS JAI" / "over Jai's shoulder" names who we're looking past.
                let before = up[up.startIndex..<r.lowerBound].suffix(8)
                if before.contains("OTS") || before.contains("OVER") { continue }
                if best == nil || r.lowerBound < best!.1 { best = (c, r.lowerBound) }
            }
        }
        return best?.0
    }

    private static func ranges(of word: String, in text: String) -> [Range<String.Index>] {
        var out: [Range<String.Index>] = []
        var start = text.startIndex
        while let r = text.range(of: "\\b\(NSRegularExpression.escapedPattern(for: word))\\b", options: .regularExpression,
                                 range: start..<text.endIndex) {
            out.append(r); start = r.upperBound
        }
        return out
    }

    // MARK: 2 — Structure

    static func suggest(setups raw: [FilmSetup], script: ScriptBreakdown?, shotList: ShotList?) -> StructurePlan {
        let (setups, shotListNotes) = reconcile(raw, shotList: shotList, script: script)
        let placements = place(setups, script: script)
        let byCode = Dictionary(uniqueKeysWithValues: setups.map { ($0.code, $0) })
        var sections: [StructurePlan.Section] = []
        var used = Set<String>()
        var warnings = placements.values.compactMap(\.warning).sorted() + shotListNotes

        if let script {
            for scene in script.scenes {
                let mine = setups.filter { placements[$0.code]?.scene == scene.number }
                if mine.isEmpty {
                    sections.append(.init(title: sectionTitle(scene), blocks: [.card("Scene \(scene.number) — no footage found")],
                                          note: "Nothing shot or read for this scene yet."))
                    continue
                }
                mine.forEach { used.insert($0.code) }
                sections.append(buildScene(scene, setups: mine, placements: placements, characters: script.characters))
            }
        }
        // Footage the script doesn't account for (or no script at all): slate order.
        let rest = setups.filter { !used.contains($0.code) && $0.kind != .noSlate }
        let restScenes = Dictionary(grouping: rest) { s -> String in
            placements[s.code]?.scene ?? s.slateScene.flatMap { baseScene($0, scriptScenes: []) } ?? "?"
        }
        for key in restScenes.keys.sorted(by: { $0.localizedStandardCompare($1) == .orderedAscending }) {
            let list = restScenes[key]!.sorted { letterKey($0, base: key).localizedStandardCompare(letterKey($1, base: key)) == .orderedAscending }
            list.forEach { used.insert($0.code) }
            let title = script == nil ? "Scene \(key)" : "Scene \(key) — not in the script"
            sections.append(.init(title: title, blocks: list.map { .shot(.init(setup: $0.code, cue: nil)) },
                                  note: script == nil ? "In setup order. Add the script to order dialogue and interlace coverage." : nil))
        }
        let unplaced = setups.filter { !used.contains($0.code) }.map(\.code)
        if !unplaced.isEmpty { warnings.append("\(unplaced.count) clip\(unplaced.count == 1 ? "" : "s") without a slate couldn't be placed") }

        let heard = placements.values.filter { $0.via == .dialogue }.count
        var summary = script == nil
            ? "Ordered by scene and setup. Add the script to sequence dialogue and interlace coverage."
            : "\(sections.count) scenes from \(script!.sourceName). \(heard) of \(setups.count) setups placed by their dialogue."
        if !warnings.isEmpty { summary += " " + warnings.joined(separator: ". ") + "." }
        _ = byCode
        return StructurePlan(sections: sections, unplaced: unplaced, summary: summary, source: .rules)
    }

    static func sectionTitle(_ scene: ScriptScene) -> String {
        let h = scene.heading.count > 48 ? String(scene.heading.prefix(46)) + "…" : scene.heading
        return "Scene \(scene.number) — \(h)"
    }

    /// One scene: dialogue coverage line by line, then inserts slotted in.
    static func buildScene(_ scene: ScriptScene, setups: [FilmSetup], placements: [String: SetupPlacement],
                           characters: [String]) -> StructurePlan.Section {
        let lines = scene.lines
        let talk = lines.filter(\.isDialogue)
        let covering = setups.filter {
            $0.kind != .insert && placements[$0.code]?.range != nil && placements[$0.code]?.via != .description
        }
            .sorted { letterKey($0, base: scene.number).localizedStandardCompare(letterKey($1, base: scene.number)) == .orderedAscending }
        let singles = covering.filter(isSingle)
        let subjects = Dictionary(uniqueKeysWithValues: singles.map { ($0.code, subject($0, characters: characters)) })
        var speakerSetup: [String: String] = [:]
        for (code, who) in subjects { if let who, speakerSetup[who] == nil { speakerSetup[who] = code } }

        // (position, shot, isSingle)
        var timeline: [(pos: Double, shot: StructurePlan.Shot, single: Bool)] = []
        var previous: String?
        for (i, line) in talk.enumerated() {
            let candidates = covering.filter { placements[$0.code]!.range!.contains(line.index) }
            guard !candidates.isEmpty else { continue }
            var pick: FilmSetup
            if i == 0 || previous == nil {
                pick = candidates.min { widerFirst($0, $1, scene.number) }!          // open wide
            } else {
                let singlesHere = candidates.filter(isSingle)
                let who = line.character ?? ""
                if let code = speakerSetup[who], let s = singlesHere.first(where: { $0.code == code }) {
                    pick = s
                } else if !singlesHere.isEmpty {
                    // Unknown subjects: give each speaker their own single, in letter order.
                    let taken = Set(speakerSetup.values)
                    if let free = singlesHere.first(where: { !taken.contains($0.code) }) {
                        speakerSetup[who] = free.code; pick = free
                    } else { pick = singlesHere.first! }
                } else {
                    pick = candidates.first { $0.code == previous } ?? candidates.min { widerFirst($0, $1, scene.number) }!
                }
            }
            if pick.code != previous {
                timeline.append((Double(line.index), .init(setup: pick.code, cue: cue(line)), isSingle(pick)))
                previous = pick.code
            }
        }
        // Covering setups that never won a line (safeties, alternate angles) go at
        // the end of the scene, labelled with what they cover, so nothing is lost.
        let shown = Set(timeline.map(\.shot.setup))
        let end = Double(lines.last?.index ?? 0) + 1
        for (k, s) in covering.filter({ !shown.contains($0.code) }).enumerated() {
            let first = talk.first { placements[s.code]!.range!.contains($0.index) }
            timeline.append((end + Double(k) * 0.01,
                             .init(setup: s.code, cue: "Alternate — " + (first.map(cue) ?? "same lines")), false))
        }

        // Inserts, POVs, cutaways: by description, else by setup letter, else scene start.
        let silent = setups.filter { !covering.contains($0) }
        let lettered = setups.sorted { letterKey($0, base: scene.number).localizedStandardCompare(letterKey($1, base: scene.number)) == .orderedAscending }
        for s in silent {
            var pos: Double
            if let r = placements[s.code]?.range { pos = Double(r.lowerBound) + 0.5 }
            else if let i = lettered.firstIndex(of: s),
                    let prev = lettered[..<i].last(where: { p in timeline.contains { $0.shot.setup == p.code } }),
                    let at = timeline.first(where: { $0.shot.setup == prev.code })?.pos {
                pos = at + 0.6
            } else {
                pos = Double(lines.first?.index ?? 0) - 1 + Double(lettered.firstIndex(of: s) ?? 0) * 0.01
            }
            timeline.append((pos, .init(setup: s.code, cue: nil), false))
        }
        timeline.sort { a, b in
            a.pos != b.pos ? a.pos < b.pos : a.shot.setup.localizedStandardCompare(b.shot.setup) == .orderedAscending
        }

        // Runs that cut between two or more singles become one Convo group;
        // inserts between them stay inside the group.
        var blocks: [StructurePlan.Block] = []
        var i = 0
        while i < timeline.count {
            if timeline[i].single {
                var j = i
                var run: [StructurePlan.Shot] = []
                while j < timeline.count, timeline[j].single || (j + 1 < timeline.count && timeline[j + 1].single && !run.isEmpty) {
                    run.append(timeline[j].shot); j += 1
                }
                let distinct = Set(run.filter { byIsSingle($0, timeline) }.map(\.setup))
                if run.count >= 3, distinct.count >= 2 {
                    // Named for who speaks in the run.
                    let from = timeline[i].pos, to = j < timeline.count ? timeline[j].pos : .infinity
                    var names: [String] = []
                    for l in talk where Double(l.index) >= from && Double(l.index) < to {
                        if let c = l.character.map(displayName), !names.contains(c) { names.append(c) }
                    }
                    blocks.append(.group(title: names.count >= 2 ? "Convo — " + names.joined(separator: " / ") : "Convo",
                                         shots: run))
                    i = j; continue
                }
            }
            blocks.append(.shot(timeline[i].shot)); i += 1
        }
        let note = scene.intercut ? "The script intercuts this scene — Refine Structure can weave it with its partner." : nil
        return .init(title: sectionTitle(scene), blocks: blocks, note: note)
    }

    private static func byIsSingle(_ shot: StructurePlan.Shot, _ timeline: [(pos: Double, shot: StructurePlan.Shot, single: Bool)]) -> Bool {
        timeline.first { $0.shot == shot }?.single ?? false
    }

    static func cue(_ line: ScriptLine) -> String {
        let t = line.text.count > 48 ? String(line.text.prefix(46)) + "…" : line.text
        return "\(line.character.map(displayName) ?? ""): “\(t)”"
    }

    /// "KAT" → "Kat"; short roles stay as written ("PA", "AD").
    static func displayName(_ c: String) -> String { c.count <= 2 ? c : c.capitalized }

    /// Wider first; ties go to the earlier setup letter.
    static func widerFirst(_ a: FilmSetup, _ b: FilmSetup, _ scene: String) -> Bool {
        let ta = tightness(a, widest: true), tb = tightness(b, widest: true)
        if ta != tb { return ta < tb }
        return letterKey(a, base: scene).localizedStandardCompare(letterKey(b, base: scene)) == .orderedAscending
    }
}
