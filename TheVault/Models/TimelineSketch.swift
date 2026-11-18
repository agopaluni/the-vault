//
//  TimelineSketch.swift
//  The Vault
//
//  A rough edit you block out before building it in an NLE: sections (a scene,
//  a sequence, an act) holding blocks in order. Blocks reference clips — the
//  same clip can appear any number of times, so scenes can be interlaced
//  (1E before 1B, or cutting back and forth) — or are text cards standing in
//  for something not shot yet. Not a player: blocks are whole clips with an
//  optional note ("from 'I can't keep doing this'").
//

import Foundation

struct TimelineSketch: Codable, Hashable {
    var sections: [SketchSection] = []

    var blocks: [SketchBlock] { sections.flatMap(\.blocks) }
    var isEmpty: Bool { sections.allSatisfy { $0.blocks.isEmpty } }

    /// Clip IDs in sketch order (repeats kept — that's how interlacing reads).
    var clipOrder: [UUID] { blocks.compactMap(\.itemID) }

    // MARK: Editing (pure, so it can be tested without the app)

    func locate(_ blockID: UUID) -> (section: Int, block: Int)? {
        for (si, section) in sections.enumerated() {
            if let bi = section.blocks.firstIndex(where: { $0.id == blockID }) { return (si, bi) }
        }
        return nil
    }

    /// Section index for `id`, else the last; creates "Sequence 1" if none exist.
    private mutating func sectionIndex(_ id: UUID?) -> Int {
        if sections.isEmpty { sections.append(SketchSection(title: "Sequence 1")) }
        return id.flatMap { id in sections.firstIndex { $0.id == id } } ?? sections.count - 1
    }

    mutating func insert(_ blocks: [SketchBlock], into sectionID: UUID?, at index: Int? = nil) {
        let si = sectionIndex(sectionID)
        let at = min(max(0, index ?? sections[si].blocks.count), sections[si].blocks.count)
        sections[si].blocks.insert(contentsOf: blocks, at: at)
    }

    /// Move a block so it lands before the block now at `index` in the
    /// destination (end if nil) — same section or another.
    mutating func move(_ blockID: UUID, to sectionID: UUID, at index: Int?) {
        guard let from = locate(blockID),
              let to = sections.firstIndex(where: { $0.id == sectionID }) else { return }
        var target = index ?? sections[to].blocks.count
        if from.section == to, from.block < target { target -= 1 }   // removal shifts later indices
        let block = sections[from.section].blocks.remove(at: from.block)
        target = min(max(0, target), sections[to].blocks.count)
        sections[to].blocks.insert(block, at: target)
    }

    mutating func remove(_ blockIDs: Set<UUID>) {
        for i in sections.indices { sections[i].blocks.removeAll { blockIDs.contains($0.id) } }
    }

    /// A copy right after the original (fresh id) — reuse a take to interlace.
    mutating func duplicate(_ blockID: UUID) {
        guard let at = locate(blockID) else { return }
        var copy = sections[at.section].blocks[at.block]
        copy.id = UUID()
        sections[at.section].blocks.insert(copy, at: at.block + 1)
    }

    mutating func update(_ blockID: UUID, _ change: (inout SketchBlock) -> Void) {
        guard let at = locate(blockID) else { return }
        change(&sections[at.section].blocks[at.block])
    }

    mutating func removeSections(_ ids: Set<UUID>) {
        sections.removeAll { ids.contains($0.id) }
    }

    mutating func moveSection(_ sectionID: UUID, by offset: Int) {
        guard let i = sections.firstIndex(where: { $0.id == sectionID }) else { return }
        let j = min(max(0, i + offset), sections.count - 1)
        guard i != j else { return }
        sections.insert(sections.remove(at: i), at: j)
    }
}

struct SketchSection: Codable, Hashable, Identifiable {
    var id = UUID()
    var title: String
    var blocks: [SketchBlock] = []
}

struct SketchBlock: Codable, Hashable, Identifiable {
    enum Kind: Codable, Hashable {
        case clip(UUID)          // a MediaItem
        case card(String)        // placeholder: "Title", "Missing: CU of Maya", "VO"
    }

    var id = UUID()
    var kind: Kind
    var note: String?

    var itemID: UUID? {
        if case .clip(let id) = kind { return id }
        return nil
    }

    var cardText: String? {
        if case .card(let text) = kind { return text }
        return nil
    }

    /// Placeholder length used for cards in runtime totals.
    static let cardSeconds = 3.0
}

/// Stable colour per scene so interlaced scenes read at a glance.
enum SceneColor {
    private static let palette = ["#FF8A5B", "#5BC0EB", "#9BC53D", "#E55934", "#A78BFA",
                                  "#FDE74C", "#F472B6", "#34D399", "#60A5FA", "#FBBF24",
                                  "#F87171", "#2DD4BF"]

    /// Same scene → same colour every launch (not Swift's randomized hash).
    static func hex(for scene: String) -> String {
        var h: UInt32 = 2166136261
        for b in scene.uppercased().utf8 { h = (h ^ UInt32(b)) &* 16777619 }
        return palette[Int(h % UInt32(palette.count))]
    }
}
