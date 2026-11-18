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

    /// Every clip/card in cut order, with groups opened up.
    var blocks: [SketchBlock] { sections.flatMap { $0.blocks.flatMap(\.leaves) } }
    var isEmpty: Bool { sections.allSatisfy { $0.blocks.isEmpty } }

    /// Clip IDs in sketch order (repeats kept — that's how interlacing reads).
    var clipOrder: [UUID] { blocks.compactMap(\.itemID) }

    // MARK: Addressing (pure, so it can be tested without the app)

    /// Where a block lives: a section, its index there, and — for a shot
    /// inside a group — its index within that group.
    struct Path: Equatable {
        var section: Int
        var index: Int
        var child: Int?
    }

    func path(of id: UUID) -> Path? {
        for (si, section) in sections.enumerated() {
            for (bi, block) in section.blocks.enumerated() {
                if block.id == id { return Path(section: si, index: bi, child: nil) }
                if let ci = block.group?.blocks.firstIndex(where: { $0.id == id }) {
                    return Path(section: si, index: bi, child: ci)
                }
            }
        }
        return nil
    }

    func block(_ id: UUID) -> SketchBlock? {
        guard let p = path(of: id) else { return nil }
        let top = sections[p.section].blocks[p.index]
        return p.child.map { top.group!.blocks[$0] } ?? top
    }

    /// The group a block sits in, if any.
    func parentGroup(of id: UUID) -> UUID? {
        guard let p = path(of: id), p.child != nil else { return nil }
        return sections[p.section].blocks[p.index].id
    }

    /// Section index for `id`, else the last; creates "Sequence 1" if none exist.
    private mutating func sectionIndex(_ id: UUID?) -> Int {
        if sections.isEmpty { sections.append(SketchSection(title: "Sequence 1")) }
        return id.flatMap { id in sections.firstIndex { $0.id == id } } ?? sections.count - 1
    }

    /// The list a group's shots or a section's blocks live in.
    private func container(section si: Int, group: UUID?) -> [SketchBlock]? {
        guard let group else { return sections[si].blocks }
        return sections[si].blocks.first { $0.id == group }?.group?.blocks
    }

    private mutating func setContainer(section si: Int, group: UUID?, _ list: [SketchBlock]) {
        guard let group else { sections[si].blocks = list; return }
        guard let gi = sections[si].blocks.firstIndex(where: { $0.id == group }),
              case .group(var g) = sections[si].blocks[gi].kind else { return }
        g.blocks = list
        sections[si].blocks[gi].kind = .group(g)
    }

    // MARK: Editing

    /// Insert at `index` in a section — or inside `group` when given.
    mutating func insert(_ blocks: [SketchBlock], into sectionID: UUID?, at index: Int? = nil, inGroup group: UUID? = nil) {
        let si = sectionIndex(sectionID)
        // Groups don't nest: a group dropped into a group adds its shots.
        let incoming = group == nil ? blocks : blocks.flatMap(\.leaves)
        guard var list = container(section: si, group: group) else { return }
        let at = min(max(0, index ?? list.count), list.count)
        list.insert(contentsOf: incoming, at: at)
        setContainer(section: si, group: group, list)
    }

    /// Take a block out (anywhere). A group left empty is removed.
    @discardableResult
    private mutating func take(_ id: UUID) -> SketchBlock? {
        guard let p = path(of: id) else { return nil }
        if let ci = p.child {
            guard case .group(var g) = sections[p.section].blocks[p.index].kind else { return nil }
            let block = g.blocks.remove(at: ci)
            if g.blocks.isEmpty { sections[p.section].blocks.remove(at: p.index) }
            else { sections[p.section].blocks[p.index].kind = .group(g) }
            return block
        }
        return sections[p.section].blocks.remove(at: p.index)
    }

    /// Move a block so it lands before the block now at `index` in the
    /// destination (end if nil): a section, or a group inside it. A group
    /// can't go inside another group — its shots go in instead.
    mutating func move(_ blockID: UUID, to sectionID: UUID, at index: Int?, inGroup group: UUID? = nil) {
        guard blockID != group,
              let to = sections.firstIndex(where: { $0.id == sectionID }),
              let target = container(section: to, group: group) else { return }
        // Anchor on the block we're dropping before, so removal can't shift it.
        let anchor: UUID? = index.flatMap { $0 < target.count ? target[$0].id : nil }
        if anchor == blockID { return }
        guard let moving = take(blockID) else { return }
        guard let to2 = sections.firstIndex(where: { $0.id == sectionID }),
              var list = container(section: to2, group: group) else {
            // The destination group vanished (it held only this block) — put it back.
            insert([moving], into: sectionID, at: index); return
        }
        let at = anchor.flatMap { a in list.firstIndex { $0.id == a } } ?? list.count
        list.insert(contentsOf: group == nil ? [moving] : moving.leaves, at: at)
        setContainer(section: to2, group: group, list)
    }

    mutating func remove(_ blockIDs: Set<UUID>) {
        for id in blockIDs { take(id) }
    }

    /// A copy right after the original (fresh ids) — reuse a take to interlace.
    mutating func duplicate(_ blockID: UUID) {
        guard let p = path(of: blockID), let original = block(blockID) else { return }
        let copy = original.copyWithNewIDs()
        let si = p.section
        let group = p.child == nil ? nil : sections[si].blocks[p.index].id
        guard var list = container(section: si, group: group) else { return }
        list.insert(copy, at: (p.child ?? p.index) + 1)
        setContainer(section: si, group: group, list)
    }

    mutating func update(_ blockID: UUID, _ change: (inout SketchBlock) -> Void) {
        guard let p = path(of: blockID) else { return }
        if let ci = p.child {
            guard case .group(var g) = sections[p.section].blocks[p.index].kind else { return }
            change(&g.blocks[ci])
            sections[p.section].blocks[p.index].kind = .group(g)
        } else {
            change(&sections[p.section].blocks[p.index])
        }
    }

    // MARK: Groups

    /// Bind blocks into a named group where the first of them sits. Blocks keep
    /// their cut order; shots already in a group are pulled out of it.
    @discardableResult
    mutating func group(_ ids: Set<UUID>, title: String) -> UUID? {
        // Cut order: a selected top-level block (or whole group), else any
        // selected shots inside a group.
        var ordered: [UUID] = []
        for section in sections {
            for b in section.blocks {
                if ids.contains(b.id) { ordered.append(b.id) }
                else if let g = b.group { ordered += g.blocks.map(\.id).filter(ids.contains) }
            }
        }
        guard let first = ordered.first, let p = path(of: first) else { return nil }
        let sectionID = sections[p.section].id
        // Where the group goes: the top-level slot of the first block.
        let anchorTop = sections[p.section].blocks[p.index].id
        var members: [SketchBlock] = []
        for id in ordered { if let b = take(id) { members.append(contentsOf: b.leaves) } }
        guard !members.isEmpty, let si = sections.firstIndex(where: { $0.id == sectionID }) else { return nil }
        let at = sections[si].blocks.firstIndex { $0.id == anchorTop } ?? min(p.index, sections[si].blocks.count)
        let g = SketchBlock(kind: .group(SketchGroup(title: title, blocks: members)))
        sections[si].blocks.insert(g, at: at)
        return g.id
    }

    /// Break a group back into its shots, in place.
    mutating func ungroup(_ groupID: UUID) {
        guard let p = path(of: groupID), p.child == nil,
              let g = sections[p.section].blocks[p.index].group else { return }
        sections[p.section].blocks.replaceSubrange(p.index...p.index, with: g.blocks)
    }

    mutating func setGroupCollapsed(_ groupID: UUID, _ collapsed: Bool) {
        update(groupID) { b in
            if case .group(var g) = b.kind { g.collapsed = collapsed; b.kind = .group(g) }
        }
    }

    mutating func renameGroup(_ groupID: UUID, to title: String) {
        update(groupID) { b in
            if case .group(var g) = b.kind { g.title = title; b.kind = .group(g) }
        }
    }

    // MARK: Sections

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
        case group(SketchGroup)  // a named run of shots: "Convo — Maya / Jai OTS"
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

    var group: SketchGroup? {
        if case .group(let g) = kind { return g }
        return nil
    }

    /// This block, or a group's shots.
    var leaves: [SketchBlock] { group?.blocks ?? [self] }

    func copyWithNewIDs() -> SketchBlock {
        var copy = self
        copy.id = UUID()
        if case .group(var g) = kind {
            g.blocks = g.blocks.map { $0.copyWithNewIDs() }
            copy.kind = .group(g)
        }
        return copy
    }

    /// Placeholder length used for cards in runtime totals.
    static let cardSeconds = 3.0
}

/// Shots bound together because they cut as one unit — a conversation's
/// interlaced OTS coverage, an establishing B-roll run. Collapses to one block.
struct SketchGroup: Codable, Hashable {
    var title: String
    var blocks: [SketchBlock]
    var collapsed = false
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
