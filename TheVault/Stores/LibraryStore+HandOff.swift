//
//  LibraryStore+HandOff.swift
//  The Vault
//
//  The last step: hand the logged project to an editor. Builds the NLE files
//  (see NLEExport) from the project's clips and Sketch, reading each clip's
//  source timecode off the main thread. NG takes are left out.
//

import Foundation
import AVFoundation

enum EditorFormat: String, CaseIterable, Identifiable {
    case premiere, finalCut
    var id: String { rawValue }

    var title: String {
        switch self {
        case .premiere: return "Premiere Pro / DaVinci Resolve"
        case .finalCut: return "Final Cut Pro"
        }
    }
    var fileExtension: String { self == .premiere ? "xml" : "fcpxml" }
    var symbolName: String { self == .premiere ? "doc.badge.gearshape" : "doc.richtext" }
}

/// Which clips go in the hand-off.
enum HandOffScope: String, CaseIterable, Identifiable {
    case keepers = "Everything except NG"
    case circled = "Circled takes only"
    var id: String { rawValue }
}

extension MediaItem {
    /// NG — the user marked this take no good. Left out of hand-offs.
    var isNG: Bool { effectiveReviewState == .discarded }

    /// How the clip is named in an editor's bin.
    var editorName: String {
        if let st = effectiveSceneTake, effectiveSlateStatus != .needsReview { return st.label }
        if let ins = insert { return ins.name.isEmpty ? "\(ins.scene) Insert" : "\(ins.scene) Insert — \(ins.name)" }
        switch effectiveSlateStatus {
        case .roomTone?: return roomTone.map { "Room Tone — \($0.location)" } ?? "Room Tone"
        case .noSlate?: return shotDescription.map { "No Slate — \($0)" } ?? (filename as NSString).deletingPathExtension
        case .needsReview?: return effectiveSceneTake.map { "\($0.label)?" } ?? (filename as NSString).deletingPathExtension
        default: return displayName
        }
    }

    /// The bin a clip lands in.
    var editorBin: String {
        if effectiveSlateStatus == .needsReview { return "Needs Review" }
        if let scene = effectiveScene { return "Scene \(scene)" }
        switch effectiveSlateStatus {
        case .roomTone?: return "Room Tone"
        case .noSlate?: return "No Slate"
        default: return "Clips"
        }
    }
}

extension LibraryStore {

    /// Video clips that would go into a hand-off, in scene/take order.
    func handOffItems(_ projectID: UUID, scope: HandOffScope) -> [MediaItem] {
        let videos = items(inProject: projectID).filter { $0.kind == .video && !$0.isNG }
        let chosen = scope == .circled ? videos.filter { $0.isCircled == true } : videos
        return sortedBySceneTake(chosen)
    }

    /// Writes one NLE file. `includeSketch` adds the Sketch as a sequence /
    /// project (its clips are always included in the bins too);
    /// `sceneTimelines` adds one per scene with its takes in order.
    func exportForEditor(_ projectID: UUID, format: EditorFormat, scope: HandOffScope,
                         includeSketch: Bool, sceneTimelines: Bool, to fileURL: URL) {
        guard !isExporting, let project = project(projectID) else { return }
        var list = handOffItems(projectID, scope: scope)
        let sketch = sketch(for: projectID)
        if includeSketch {
            // Sketch clips belong in the file even when they aren't circled.
            let have = Set(list.map(\.id))
            let extra = sketch.clipOrder.filter { !have.contains($0) }.compactMap { item($0) }
                .filter { $0.kind == .video }
            var seen = Set<UUID>()
            list += extra.filter { seen.insert($0.id).inserted }
        }
        let reachable = list.filter { $0.isReadable }
        guard !reachable.isEmpty else {
            exportResult = list.isEmpty
                ? "Nothing to hand off — no clips match (circle some takes, or include everything except NG)."
                : "The clips' files aren't reachable — is the drive connected?"
            return
        }
        let missing = list.count - reachable.count
        let scoped = Set(handOffItems(projectID, scope: scope).map(\.id))

        // Plain values for the background task.
        struct Snapshot { let id: UUID; let url: URL; let fps: Double?; let seconds: Double
                          let width: Int; let height: Int; let name: String; let scene: String?
                          let take: Int?; let circled: Bool; let size: String?; let location: String?
                          let note: String?; let bin: String }
        let snaps = reachable.map { it in
            Snapshot(id: it.id, url: it.url, fps: it.frameRate, seconds: it.duration ?? 0,
                     width: it.pixelWidth, height: it.pixelHeight, name: it.editorName,
                     scene: it.effectiveScene, take: it.effectiveSceneTake?.take,
                     circled: it.isCircled == true, size: it.shotSize, location: it.effectiveLocation,
                     note: it.roomTone?.note, bin: it.editorBin)
        }
        let sketchEntries: [(section: String, itemID: UUID?, card: String?)] = includeSketch
            ? sketch.sections.flatMap { s in s.blocks.flatMap(\.leaves).map { (s.title, $0.itemID, $0.cardText) } }
            : []
        let name = project.name

        isExporting = true
        exportProgress = 0
        exportResult = nil
        exportStatusText = "Reading timecode…"
        Task.detached(priority: .userInitiated) { [weak self] in
            var clips: [ExportClip] = []
            var idFor: [UUID: String] = [:]
            var withTC = 0
            var chosenKeys = Set<String>()
            for (i, s) in snaps.enumerated() {
                let rate = ExportRate.from(s.fps)
                let tc = Timecode.read(s.url, fps: rate.fps)
                let channels = await Self.audioChannels(s.url)
                if tc != nil { withTC += 1 }
                let key = "c\(i + 1)"
                idFor[s.id] = key
                if scoped.contains(s.id) { chosenKeys.insert(key) }
                clips.append(ExportClip(id: key, name: s.name, url: s.url,
                                        durationFrames: max(1, Int((s.seconds * rate.fps).rounded(.down))),
                                        rate: rate, width: s.width, height: s.height, audioChannels: channels,
                                        timecode: tc, scene: s.scene, take: s.take, circled: s.circled,
                                        shotSize: s.size, location: s.location, note: s.note, bin: s.bin))
                let done = i + 1
                Task { @MainActor in
                    guard self?.throttled("export", Double(done) / Double(snaps.count)) == true else { return }
                    self?.exportProgress = Double(done) / Double(snaps.count)
                }
            }
            var timelines: [ExportTimeline] = []
            if includeSketch {
                let seqRate = NLEExport.mostCommonRate(clips)
                let entries: [ExportTimelineEntry] = sketchEntries.compactMap { e in
                    if let id = e.itemID { return idFor[id].map { .clip(id: $0, section: e.section) } }
                    let frames = Int((SketchBlock.cardSeconds * seqRate.fps).rounded())
                    return .card(text: e.card ?? "Card", frames: frames, section: e.section)
                }
                if !entries.isEmpty { timelines.append(ExportTimeline(name: "\(name) — Sketch", entries: entries, bin: nil)) }
            }
            // Scene timelines hold only the clips the scope chose, not extra Sketch clips.
            let scenes = sceneTimelines ? NLEExport.sceneTimelines(clips.filter { chosenKeys.contains($0.id) }) : []
            timelines += scenes
            let text = format == .premiere
                ? NLEExport.premiereXML(project: name, clips: clips, timelines: timelines)
                : NLEExport.fcpxml(project: name, clips: clips, timelines: timelines)
            var summary: String
            do {
                try text.write(to: fileURL, atomically: true, encoding: .utf8)
                summary = "Saved \(fileURL.lastPathComponent): \(clips.count) clip\(clips.count == 1 ? "" : "s")"
                let sketchAdded = timelines.contains { $0.bin == nil }
                var timelineParts: [String] = []
                if !scenes.isEmpty { timelineParts.append("\(scenes.count) scene timeline\(scenes.count == 1 ? "" : "s")") }
                if sketchAdded { timelineParts.append("the Sketch") }
                if !timelineParts.isEmpty { summary += ", " + timelineParts.joined(separator: " and ") }
                summary += "."
                if withTC < clips.count {
                    summary += " \(clips.count - withTC) had no source timecode (they start at 00:00:00:00)."
                }
                if missing > 0 { summary += " \(missing) left out — their files aren't reachable." }
            } catch {
                summary = "Couldn't save \(fileURL.lastPathComponent): \(error.localizedDescription)"
            }
            await MainActor.run {
                self?.isExporting = false
                self?.exportStatusText = ""
                self?.exportResult = summary
            }
        }
    }
}

extension LibraryStore {
    /// Audio channels across a file's sound tracks (0 = silent or unreadable).
    nonisolated static func audioChannels(_ url: URL) async -> Int {
        let asset = AVURLAsset(url: url)
        guard let tracks = try? await asset.loadTracks(withMediaType: .audio) else { return 0 }
        var total = 0
        for t in tracks {
            guard let descs = try? await t.load(.formatDescriptions) else { continue }
            for d in descs {
                if let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(d)?.pointee {
                    total += Int(asbd.mChannelsPerFrame)
                }
            }
        }
        return min(total, 2) > 0 ? min(total, 2) : (tracks.isEmpty ? 0 : 2)
    }
}

// MARK: - Keeper rating (Circled / Usable / NG)

/// A take's standing in the edit: the one axis a filmmaker rates on set.
enum Keeper: String, CaseIterable, Identifiable {
    case circled = "Circled", usable = "Usable", ng = "NG"
    var id: String { rawValue }
    var symbolName: String {
        switch self { case .circled: return "star.fill"; case .usable: return "circle"; case .ng: return "xmark.circle" }
    }
}

extension MediaItem {
    var keeper: Keeper { isCircled == true ? .circled : (isNG ? .ng : .usable) }
}

extension LibraryStore {
    /// Circling un-NGs a take and NG uncircles it; Usable clears both. NG
    /// only hides a take from hand-offs — the file is never touched.
    func setKeeper(_ keeper: Keeper, for itemIDs: Set<UUID>) {
        recordUndo(keeper == .ng ? "Mark NG" : keeper == .circled ? "Circle Take" : "Mark Usable", items: itemIDs)
        setItems(itemIDs) { item in
            item.isCircled = keeper == .circled ? true : nil
            switch keeper {
            case .ng: item.reviewState = .discarded
            default: if item.reviewState == .discarded { item.reviewState = nil }
            }
        }
    }
}
