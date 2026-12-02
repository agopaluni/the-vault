//
//  LibraryStore+Sketch.swift
//  The Vault
//
//  Editing operations for the timeline sketch. Every change goes through
//  LibraryStore.mutateSketch, so all of them are undoable (⌘Z in the Sketch tab).
//

import Foundation

extension LibraryStore {

    // MARK: Sections

    /// New sections go at the top of the sketch, or right below `after`.
    @discardableResult
    func addSketchSection(_ projectID: UUID, title: String? = nil, after sectionID: UUID? = nil) -> UUID {
        let section = SketchSection(title: title ?? "Sequence \(sketch(for: projectID).sections.count + 1)")
        mutateSketch(projectID) { s in
            if let after = sectionID, let i = s.sections.firstIndex(where: { $0.id == after }) {
                s.sections.insert(section, at: i + 1)
            } else {
                s.sections.insert(section, at: 0)
            }
        }
        return section.id
    }

    func renameSketchSection(_ projectID: UUID, _ sectionID: UUID, to title: String) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        mutateSketch(projectID) { s in
            if let i = s.sections.firstIndex(where: { $0.id == sectionID }) { s.sections[i].title = t }
        }
    }

    func deleteSketchSection(_ projectID: UUID, _ sectionID: UUID) {
        deleteSketchSections(projectID, [sectionID])
    }

    func deleteSketchSections(_ projectID: UUID, _ sectionIDs: Set<UUID>) {
        mutateSketch(projectID) { $0.removeSections(sectionIDs) }
    }

    func moveSketchSection(_ projectID: UUID, _ sectionID: UUID, by offset: Int) {
        mutateSketch(projectID) { $0.moveSection(sectionID, by: offset) }
    }

    // MARK: Blocks

    /// Add clips (in the given order) to a section at `index` (end if nil).
    /// Creates a first section if the sketch has none.
    func insertSketchClips(_ projectID: UUID, _ itemIDs: [UUID], into sectionID: UUID?, at index: Int? = nil,
                           inGroup group: UUID? = nil) {
        guard !itemIDs.isEmpty else { return }
        mutateSketch(projectID) {
            $0.insert(itemIDs.map { SketchBlock(kind: .clip($0)) }, into: sectionID, at: index, inGroup: group)
        }
    }

    func addSketchCard(_ projectID: UUID, text: String, into sectionID: UUID?) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        mutateSketch(projectID) { $0.insert([SketchBlock(kind: .card(t.isEmpty ? "Card" : t))], into: sectionID) }
    }

    /// Move a block to `index` in a section (same or different). `index` is in
    /// the destination's coordinates before removal.
    func moveSketchBlock(_ projectID: UUID, _ blockID: UUID, to sectionID: UUID, at index: Int?,
                         inGroup group: UUID? = nil) {
        mutateSketch(projectID) { $0.move(blockID, to: sectionID, at: index, inGroup: group) }
    }

    // MARK: Groups

    /// Bind blocks into a named group ("Convo", "Establishing B-roll").
    @discardableResult
    func groupSketchBlocks(_ projectID: UUID, _ ids: Set<UUID>, title: String = "Group") -> UUID? {
        var id: UUID?
        mutateSketch(projectID) { id = $0.group(ids, title: title) }
        return id
    }

    func ungroupSketchBlock(_ projectID: UUID, _ groupID: UUID) {
        mutateSketch(projectID) { $0.ungroup(groupID) }
    }

    func setSketchGroupCollapsed(_ projectID: UUID, _ groupID: UUID, _ collapsed: Bool) {
        mutateSketch(projectID) { $0.setGroupCollapsed(groupID, collapsed) }
    }

    func renameSketchGroup(_ projectID: UUID, _ groupID: UUID, to title: String) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        mutateSketch(projectID) { $0.renameGroup(groupID, to: t) }
    }

    func removeSketchBlocks(_ projectID: UUID, _ blockIDs: Set<UUID>) {
        mutateSketch(projectID) { $0.remove(blockIDs) }
    }

    func duplicateSketchBlock(_ projectID: UUID, _ blockID: UUID) {
        mutateSketch(projectID) { $0.duplicate(blockID) }
    }

    func setSketchBlockNote(_ projectID: UUID, _ blockID: UUID, note: String) {
        let n = note.trimmingCharacters(in: .whitespacesAndNewlines)
        mutateSketch(projectID) { $0.update(blockID) { $0.note = n.isEmpty ? nil : n } }
    }

    func setSketchCardText(_ projectID: UUID, _ blockID: UUID, text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        mutateSketch(projectID) { $0.update(blockID) { $0.kind = .card(t) } }
    }

    /// Swap a block's clip for another take (keeps its place and note).
    func swapSketchClip(_ projectID: UUID, _ blockID: UUID, to itemID: UUID) {
        mutateSketch(projectID) { $0.update(blockID) { $0.kind = .clip(itemID) } }
    }

    func clearSketch(_ projectID: UUID) {
        mutateSketch(projectID) { s in s.sections = [] }
    }


    // MARK: Takes & scenes

    /// Every take of a scene in the project, in take order.
    func takes(ofScene scene: String, in projectID: UUID) -> [MediaItem] {
        sortedBySceneTake(items(inProject: projectID).filter {
            $0.effectiveSceneTake?.scene == scene && $0.effectiveSlateStatus == .detected
        })
    }

    func inserts(ofScene scene: String, in projectID: UUID) -> [MediaItem] {
        sortedBySceneTake(items(inProject: projectID).filter { $0.insert?.scene == scene })
    }

    /// The take(s) to use when building a scene: circled takes if any were
    /// picked, otherwise the latest take that isn't NG (usually the keeper).
    func bestTakes(ofScene scene: String, in projectID: UUID) -> [MediaItem] {
        let all = takes(ofScene: scene, in: projectID)
        let circled = all.filter { $0.isCircled == true }
        if !circled.isEmpty { return circled }
        return (all.last { !$0.isNG } ?? all.last).map { [$0] } ?? []
    }

    /// Scenes with takes but none circled yet (left out by "Circled takes only").
    func scenesWithoutCircledTake(in projectID: UUID) -> [String] {
        scenes(in: projectID).filter { scene in
            let all = takes(ofScene: scene, in: projectID)
            return !all.isEmpty && !all.contains { $0.isCircled == true }
        }
    }

    enum SceneFill: String, CaseIterable, Identifiable {
        case circledOnly = "Circled takes only"
        case best = "Circled takes, or the latest take where none is circled"
        case allTakes = "Every take"
        case empty = "Nothing — empty sections"
        var id: String { rawValue }
    }

    /// One section per scene, in scene order. `replace` starts over; otherwise
    /// only scenes without a section yet are added.
    func buildSketchFromScenes(_ projectID: UUID, fill: SceneFill, includeInserts: Bool, replace: Bool) {
        let scenes = self.scenes(in: projectID)
        mutateSketch(projectID) { s in
            if replace { s.sections = [] }
            let existing = Set(s.sections.map(\.title))
            for scene in scenes where !existing.contains("Scene \(scene)") {
                var clips: [MediaItem]
                switch fill {
                case .circledOnly:
                    clips = takes(ofScene: scene, in: projectID).filter { $0.isCircled == true }
                    if clips.isEmpty { continue }   // nothing picked here yet: leave the scene out
                case .best: clips = bestTakes(ofScene: scene, in: projectID)
                case .allTakes: clips = takes(ofScene: scene, in: projectID)
                case .empty: clips = []
                }
                if includeInserts, fill != .empty { clips += inserts(ofScene: scene, in: projectID) }
                s.sections.append(SketchSection(title: "Scene \(scene)",
                                                blocks: clips.map { SketchBlock(kind: .clip($0.id)) }))
            }
        }
    }

    // MARK: Runtime & shot list

    func sketchDuration(_ block: SketchBlock) -> Double {
        if let g = block.group { return g.blocks.reduce(0) { $0 + sketchDuration($1) } }
        if let id = block.itemID { return item(id)?.duration ?? 0 }
        return SketchBlock.cardSeconds
    }

    func sketchRuntime(_ blocks: [SketchBlock]) -> Double {
        blocks.reduce(0) { $0 + sketchDuration($1) }
    }

    /// Numbered shot list of the whole sketch, repeats included.
    func sketchShotListCSV(_ projectID: UUID, copiedNames: [UUID: String] = [:]) -> String {
        var rows = ["#,section,group,starts_at,type,name,scene,take,shot_size,location,circled,duration,note,original_file,copied_as"]
        var n = 0
        var clock = 0.0
        for section in sketch(for: projectID).sections {
            for (block, groupTitle) in section.blocks.flatMap({ b in b.leaves.map { ($0, b.group?.title ?? "") } }) {
                n += 1
                let d = sketchDuration(block)
                var fields = [String(n), section.title, groupTitle, Self.timecode(clock)]
                if let id = block.itemID, let it = item(id) {
                    fields += [it.isInsert ? "insert" : "clip", it.displayName, it.effectiveScene ?? "",
                               it.effectiveSceneTake?.take.map(String.init) ?? "", it.shotSize ?? "",
                               it.effectiveLocation ?? "", it.isCircled == true ? "yes" : "", String(format: "%.1f", d), block.note ?? "",
                               it.filename, copiedNames[id] ?? ""]
                } else {
                    fields += ["card", block.cardText ?? "", "", "", "", "", "", String(format: "%.1f", d),
                               block.note ?? "", "", ""]
                }
                rows.append(fields.map(Self.csvField).joined(separator: ","))
                clock += d
            }
        }
        return rows.joined(separator: "\n") + "\n"
    }

    /// "m:ss" or "h:mm:ss".
    static func timecode(_ seconds: Double) -> String {
        let t = Int(seconds.rounded())
        let h = t / 3600, m = (t % 3600) / 60, s = t % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}
