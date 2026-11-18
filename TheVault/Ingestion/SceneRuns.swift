//
//  SceneRuns.swift
//  The Vault
//
//  Shoot-level sanity checks for scene/take readings. Pure logic (no
//  Vision/Speech), applied after a detection batch.
//
//  Two facts about real footage drive it:
//   • A production names scenes one way. If its confident scenes all carry a
//     letter (1A, 2D, 4C), a bare number ("20", "1") is almost always a
//     misread — handwritten B/D/I/G read as 0/1/9, or the letter dropped.
//   • Takes are shot in runs. Clips shot just before and after a suspect clip
//     usually belong to the same scene, with the take counting up.
//
//  So: a suspect reading that fits the confident takes on BOTH sides is
//  corrected (and noted); one that fits one side is sent to review with that
//  suggestion; anything else suspect is sent to review. Confident readings and
//  the user's own choices are never touched.
//

import Foundation

enum SceneRuns {

    struct Clip {
        let id: UUID
        let date: Date?
        let group: String          // clips are only compared within a group (e.g. a card/folder)
        let scene: String?
        let take: Int?
        let trusted: Bool          // user-set, or picture and audio agreed
    }

    struct Suggestion: Equatable {
        let scene: String
        let take: Int?
        let autoAccept: Bool       // fits the run on both sides
        let note: String
    }

    enum Verdict: Equatable {
        case fine
        case suggest(Suggestion)
        case suspect(String)       // flag for review, no good suggestion
    }

    /// Digits a handwritten letter is commonly read as, by OCR or by ear.
    private static let looksLike: [Character: Set<Character>] = [
        "0": ["O", "D", "Q", "B", "U", "A"], "1": ["I", "L", "J", "T"], "2": ["Z"],
        "3": ["E", "B"], "4": ["A", "H"], "5": ["S"], "6": ["G", "B", "C"],
        "7": ["T", "F"], "8": ["B"], "9": ["G", "Q", "P"]
    ]

    /// True if `read` could be a misreading of scene `actual`: same shape with
    /// letters read as digits ("20" → "2B", "162" → "1B2"), or the letter
    /// dropped ("1" → "1L", "3" → "3E").
    static func couldBe(_ read: String, _ actual: String) -> Bool {
        if read == actual { return true }
        if SlateCombiner.sceneExtends(read, actual) { return true }
        let r = Array(read), a = Array(actual)
        guard r.count == a.count, !r.isEmpty else { return false }
        var swapped = false
        for (x, y) in zip(r, a) where x != y {
            guard looksLike[x]?.contains(y) == true else { return false }
            swapped = true
        }
        return swapped
    }

    /// Same length, differing only where a digit stands in for a letter.
    static func lookalike(_ read: String, _ actual: String) -> Bool {
        read.count == actual.count && read != actual && couldBe(read, actual)
    }

    /// A shoot "uses letters" if most of its confident scenes have one.
    static func usesLetters(_ trustedScenes: Set<String>) -> Bool {
        guard trustedScenes.count >= 3 else { return false }
        let lettered = trustedScenes.filter { $0.contains { $0.isLetter } }.count
        return Double(lettered) / Double(trustedScenes.count) >= 0.7
    }

    static func isSuspect(_ scene: String?, usesLetters: Bool) -> Bool {
        guard let scene, usesLetters else { return false }
        return !scene.contains { $0.isLetter }
    }

    /// Verdicts for every untrusted clip whose scene is suspect.
    static func check(_ clips: [Clip], window: Int = 4) -> [UUID: Verdict] {
        var out: [UUID: Verdict] = [:]
        // Each group (a card / folder) is one shoot with its own naming.
        let groups = Dictionary(grouping: clips, by: \.group)
        for (_, list) in groups {
            guard usesLetters(Set(list.filter(\.trusted).compactMap(\.scene))) else { continue }
            let ordered = list.sorted { ($0.date ?? .distantPast) < ($1.date ?? .distantPast) }
            for (i, clip) in ordered.enumerated() where !clip.trusted && isSuspect(clip.scene, usesLetters: true) {
                let read = clip.scene ?? ""
                let before = ordered[max(0, i - window)..<i].last(where: \.trusted)
                let after = ordered[(i + 1)..<min(ordered.count, i + 1 + window)].first(where: \.trusted)
                var fitsBefore = before.flatMap { $0.scene }.map { couldBe(read, $0) } ?? false
                var fitsAfter = after.flatMap { $0.scene }.map { couldBe(read, $0) } ?? false
                // A dropped letter ("1" for 1L) fits any 1-something scene, so it
                // only counts when the takes on BOTH sides agree. A same-shape
                // lookalike ("20" for 2B) is specific enough from one side.
                let sameScene = before?.scene != nil && before?.scene == after?.scene
                if !sameScene {
                    if let b = before?.scene, !lookalike(read, b) { fitsBefore = false }
                    if let a = after?.scene, !lookalike(read, a) { fitsAfter = false }
                }

                if fitsBefore || fitsAfter {
                    let scene = (fitsBefore ? before?.scene : after?.scene)!
                    let both = fitsBefore && fitsAfter && before?.scene == after?.scene
                    let take = runTake(read: clip.take,
                                       prev: before?.scene == scene ? before?.take : nil,
                                       next: after?.scene == scene ? after?.take : nil)
                    let label = take.map { "\(scene) T\($0)" } ?? scene
                    let note = both
                        ? "Slate read \(read) — matched to the \(scene) takes around it"
                        : "Slate read \(read) — the take \(fitsBefore ? "before" : "after") it is \(scene); is this \(label)?"
                    out[clip.id] = .suggest(Suggestion(scene: scene, take: take, autoAccept: both, note: note))
                } else {
                    out[clip.id] = .suspect("Scene \(read) doesn't match this shoot's lettered scenes")
                }
            }
        }
        return out
    }

    /// The take that continues the run, preferring the reading when it fits.
    static func runTake(read: Int?, prev: Int?, next: Int?) -> Int? {
        let fromPrev = prev.map { $0 + 1 }
        let fromNext = next.map { $0 - 1 }
        if let read, read == fromPrev || read == fromNext { return read }
        if let a = fromPrev, let b = fromNext, a == b { return a }
        if let read, read <= (fromPrev ?? read) + 2, read >= 1, read < 20 { return read }
        return fromPrev ?? read ?? fromNext
    }
}
