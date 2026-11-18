//
//  SketchView.swift
//  The Vault
//
//  Timeline sketcher: block out a rough edit before building it in an NLE.
//  Left: a bin of the project's clips (by scene, circled-only, shot size).
//  Right: sections of blocks you drag into any order — 1E before 1B, or
//  interlaced back and forth (a clip can be used as many times as you like).
//  Each scene has its own colour so the cut's structure reads at a glance.
//  Not a player: blocks are whole clips, sized by length, with notes.
//

import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct SketchView: View {
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.undoManager) private var undoManager
    let projectID: UUID

    @State private var selectedBlocks: Set<UUID> = []
    @State private var selectedSections: Set<UUID> = []
    @State private var confirmDeleteSections = false
    @State private var scrollTarget: UUID?
    @State private var proportional = true
    @State private var zoom: Double = 6           // points per second of footage
    @State private var showBuild = false
    @State private var editingNote: BlockEdit?
    @State private var renamingSection: UUID?
    @State private var sectionTitle = ""

    private var sketch: TimelineSketch { store.sketch(for: projectID) }

    var body: some View {
        HStack(spacing: 0) {
            SketchBin(projectID: projectID, onAdd: { ids in
                edit { store.insertSketchClips(projectID, ids, into: selectedSectionID) }
            })
            .frame(width: 280)
            Divider().overlay(Theme.stroke)
            VStack(spacing: 0) {
                toolbar
                if let msg = store.exportResult {
                    Label(msg, systemImage: "checkmark.circle").font(.caption).foregroundStyle(Theme.online)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14).padding(.vertical, 6).background(Theme.surface)
                }
                if sketch.sections.isEmpty { emptyState } else { canvas }
            }
        }
        .background(Theme.background)
        .sheet(isPresented: $showBuild) {
            BuildFromScenesSheet(hasSketch: !sketch.isEmpty) { fill, inserts, replace in
                edit { store.buildSketchFromScenes(projectID, fill: fill, includeInserts: inserts, replace: replace) }
            }
        }
        .sheet(item: $editingNote) { e in
            BlockNoteSheet(edit: e) { text in
                edit {
                    if e.isCard { store.setSketchCardText(projectID, e.blockID, text: text) }
                    else { store.setSketchBlockNote(projectID, e.blockID, note: text) }
                }
            }
        }
    }

    /// The section new clips go into: the one holding the selected block, else the last.
    private var selectedSectionID: UUID? {
        if let b = selectedBlocks.first,
           let s = sketch.sections.first(where: { $0.blocks.contains { $0.id == b } }) { return s.id }
        return sketch.sections.last?.id
    }

    /// Run a sketch edit and register it with the window's undo manager, so
    /// Edit ▸ Undo / ⌘Z steps back through sketch changes.
    private func edit(_ action: () -> Void) {
        let before = store.sketchUndo[projectID]?.count ?? 0
        action()
        guard (store.sketchUndo[projectID]?.count ?? 0) > before else { return }
        let pid = projectID
        undoManager?.registerUndo(withTarget: store) { s in s.undoSketch(pid) }
        undoManager?.setActionName("Sketch Edit")
    }

    // MARK: Toolbar

    private var toolbar: some View {
        let all = sketch.blocks
        return HStack(spacing: 10) {
            Button { showBuild = true } label: { Label("Split into Scenes…", systemImage: "rectangle.split.3x1") }
                .help("One section per scene, filled with circled takes (or the latest take)")
            Button { addSectionAtTop() } label: {
                Label("Section", systemImage: "plus.rectangle")
            }
            .help("Add a section at the top of the sketch")
            Button { edit { store.addSketchCard(projectID, text: "Card", into: selectedSectionID) } } label: {
                Label("Card", systemImage: "text.rectangle")
            }
            .help("A placeholder block: title, VO, or a shot you still need")

            Button {
                // Same history as ⌘Z, so the two never disagree.
                if undoManager?.canUndo == true { undoManager?.undo() } else { store.undoSketch(projectID) }
            } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                .disabled(!store.canUndoSketch(projectID))

            Spacer()

            Text("\(all.count) blocks · \(LibraryStore.timecode(store.sketchRuntime(all)))")
                .font(.caption.monospacedDigit()).foregroundStyle(Theme.textTertiary)

            Toggle("By length", isOn: $proportional).toggleStyle(.switch).controlSize(.mini)
                .help("Size blocks by clip length, or make them all the same width")
            if proportional {
                Slider(value: $zoom, in: 1...20).frame(width: 90).controlSize(.mini)
                    .help("Zoom")
            }

            handOffMenu
        }
        .buttonStyle(.bordered).controlSize(.small)
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(Theme.surfaceRaised)
        .overlay(alignment: .bottom) { Divider().overlay(Theme.stroke) }
    }

    private var handOffMenu: some View {
        HStack(spacing: 6) {
            // Drag this onto an NLE bin/timeline: every clip, in sketch order.
            Label("Drag", systemImage: "hand.draw")
                .font(.caption)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.stroke))
                .foregroundStyle(sketch.clipOrder.isEmpty ? Theme.textTertiary : Theme.textPrimary)
                .fileDragHandle { orderedURLs() }
                .help("Drag the sketch's clips into your editor in sketch order")

            Menu {
                Button("Copy Clips in Sketch Order…") { chooseFolder() }
                Button("Export Shot List (CSV)…") { saveShotList() }
                Divider()
                Button("Clear Sketch", role: .destructive) { edit { store.clearSketch(projectID) } }
            } label: { Label("Hand Off", systemImage: "square.and.arrow.up") }
            .fixedSize()
            .disabled(sketch.isEmpty || store.isExporting)
        }
    }

    /// Unique files in first-appearance order (an editor can't take one file twice).
    private func orderedURLs() -> [URL] {
        var seen = Set<UUID>()
        return sketch.clipOrder.filter { seen.insert($0).inserted }.compactMap { store.item($0)?.url }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Copy Here"
        panel.message = "Clips are copied as 001_…, 002_… in sketch order, with a shot list. Originals are untouched."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        store.copySketchInOrder(projectID, to: url)
    }

    private func saveShotList() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "\(store.project(projectID)?.name ?? "Sketch") Shot List.csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try store.sketchShotListCSV(projectID).write(to: url, atomically: true, encoding: .utf8)
            store.exportResult = "Saved shot list to \(url.lastPathComponent)."
        } catch {
            store.exportResult = "Couldn't save the shot list: \(error.localizedDescription)"
        }
    }

    // MARK: Canvas

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "rectangle.split.3x1").font(.system(size: 40)).foregroundStyle(Theme.textTertiary)
            Text("Sketch your cut").foregroundStyle(Theme.textSecondary)
            Text("Drag clips in from the left, or split into scenes to start with each scene's best take. "
                 + "Then drag blocks into any order — interlace scenes, reuse a take, add cards for what's missing.")
                .font(.caption).foregroundStyle(Theme.textTertiary)
                .multilineTextAlignment(.center).frame(maxWidth: 420)
            HStack {
                Button("Split into Scenes…") { showBuild = true }.buttonStyle(.borderedProminent).tint(Theme.accent)
                Button("Empty Section") { addSectionAtTop() }.buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onDrop(of: [.text], isTargeted: nil) { providers in
            SketchDrop.load(providers) { payload in handle(payload, section: nil, index: nil) }
            return true
        }
    }

    /// New sections go at the top; scroll up to show it.
    private func addSectionAtTop() {
        var newID: UUID?
        edit { newID = store.addSketchSection(projectID) }
        scrollTarget = newID
    }

    private var canvas: some View {
        VStack(spacing: 0) {
            if !selectedSections.isEmpty { sectionSelectionBar }
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(Array(sketch.sections.enumerated()), id: \.element.id) { i, section in
                            sectionView(section, index: i).id(section.id)
                        }
                    }
                    .padding(14)
                    .padding(.bottom, 40)
                }
                .onChange(of: scrollTarget) { target in
                    guard let target else { return }
                    withAnimation { proxy.scrollTo(target, anchor: .top) }
                    scrollTarget = nil
                }
            }
        }
        .onTapGesture { selectedBlocks = [] }
        .background(Theme.background)
        .background(deleteShortcut)
        .onChange(of: sketch.sections.map(\.id)) { ids in selectedSections.formIntersection(ids) }
        .confirmationDialog(deleteSectionsTitle, isPresented: $confirmDeleteSections, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { deleteSelectedSections() }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Only the sketch changes — clips stay in the project. You can undo with ⌘Z.")
        }
    }

    private var deleteSectionsTitle: String {
        let blocks = sketch.sections.filter { selectedSections.contains($0.id) }.reduce(0) { $0 + $1.blocks.count }
        let n = selectedSections.count
        return "Delete \(n) section\(n == 1 ? "" : "s")" + (blocks > 0 ? " and \(blocks) block\(blocks == 1 ? "" : "s")?" : "?")
    }

    private func deleteSelectedSections() {
        edit { store.deleteSketchSections(projectID, selectedSections) }
        selectedSections = []
    }

    private var sectionSelectionBar: some View {
        HStack(spacing: 12) {
            Text("\(selectedSections.count) section\(selectedSections.count == 1 ? "" : "s") selected")
                .font(.callout.weight(.medium))
            Button("Select All") { selectedSections = Set(sketch.sections.map(\.id)) }
            Button("Delete…", role: .destructive) { confirmDeleteSections = true }
            Spacer()
            Button("Clear") { selectedSections = [] }
        }
        .buttonStyle(.bordered).controlSize(.small)
        .padding(.horizontal, 14).padding(.vertical, 6)
        .background(Theme.accent.opacity(0.12))
        .overlay(alignment: .bottom) { Divider().overlay(Theme.stroke) }
    }

    /// ⌘⌫ removes the selected blocks, or (after confirming) the selected
    /// sections. Plain ⌫ would fire while typing in search.
    private var deleteShortcut: some View {
        Button("") {
            if !selectedSections.isEmpty { confirmDeleteSections = true; return }
            edit { store.removeSketchBlocks(projectID, selectedBlocks) }
            selectedBlocks = []
        }
            .keyboardShortcut(.delete, modifiers: .command)
            .disabled(selectedBlocks.isEmpty && selectedSections.isEmpty)
            .opacity(0)
            .accessibilityHidden(true)
    }

    private func sectionView(_ section: SketchSection, index: Int) -> some View {
        let isSelected = selectedSections.contains(section.id)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button {
                    if isSelected { selectedSections.remove(section.id) } else { selectedSections.insert(section.id) }
                } label: {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(isSelected ? Theme.accent : Theme.textTertiary)
                }
                .buttonStyle(.plain)
                .help("Select sections to delete several at once")
                if renamingSection == section.id {
                    TextField("Section name", text: $sectionTitle)
                        .textFieldStyle(.roundedBorder).frame(width: 220)
                        .onSubmit {
                            edit { store.renameSketchSection(projectID, section.id, to: sectionTitle) }
                            renamingSection = nil
                        }
                } else {
                    Text(section.title).font(.headline).foregroundStyle(Theme.textPrimary)
                        .onTapGesture(count: 2) { sectionTitle = section.title; renamingSection = section.id }
                }
                sceneStrip(section)
                Text("\(section.blocks.count) · \(LibraryStore.timecode(store.sketchRuntime(section.blocks)))")
                    .font(.caption.monospacedDigit()).foregroundStyle(Theme.textTertiary)
                Spacer()
                Menu {
                    Button("Rename…") { sectionTitle = section.title; renamingSection = section.id }
                    Button("Add Card") { edit { store.addSketchCard(projectID, text: "Card", into: section.id) } }
                    Button("Add Section Below") { edit { store.addSketchSection(projectID, after: section.id) } }
                    Divider()
                    Button("Move Up") { edit { store.moveSketchSection(projectID, section.id, by: -1) } }
                        .disabled(index == 0)
                    Button("Move Down") { edit { store.moveSketchSection(projectID, section.id, by: 1) } }
                        .disabled(index == sketch.sections.count - 1)
                    Divider()
                    Button("Select All Sections") { selectedSections = Set(sketch.sections.map(\.id)) }
                    Button("Delete Section", role: .destructive) {
                        edit { store.deleteSketchSection(projectID, section.id) }
                    }
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).fixedSize()
            }

            ScrollView(.horizontal, showsIndicators: true) {
                HStack(alignment: .top, spacing: 4) {
                    ForEach(Array(section.blocks.enumerated()), id: \.element.id) { bi, block in
                        blockView(block, section: section, index: bi)
                    }
                    endDropZone(section)
                }
                .padding(.vertical, 4)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(isSelected ? Theme.accent.opacity(0.08) : Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(isSelected ? Theme.accent : Theme.stroke,
                                                                 lineWidth: isSelected ? 2 : 1))
    }

    /// Coloured dots for the scenes this section draws from (shows interlacing).
    private func sceneStrip(_ section: SketchSection) -> some View {
        var scenes: [String] = []
        for b in section.blocks {
            if let id = b.itemID, let sc = store.item(id)?.effectiveScene, !scenes.contains(sc) { scenes.append(sc) }
        }
        return HStack(spacing: 4) {
            ForEach(scenes.prefix(8), id: \.self) { sc in
                Text(sc).font(.caption2.weight(.bold))
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(Capsule().fill((Color(hex: SceneColor.hex(for: sc)) ?? Theme.accent).opacity(0.85)))
                    .foregroundStyle(.black)
            }
        }
    }

    private func blockWidth(_ block: SketchBlock) -> CGFloat {
        guard proportional else { return 130 }
        return CGFloat(min(560, max(70, store.sketchDuration(block) * zoom)))
    }

    private func blockView(_ block: SketchBlock, section: SketchSection, index: Int) -> some View {
        SketchBlockView(block: block, item: block.itemID.flatMap { store.item($0) },
                        width: blockWidth(block), isSelected: selectedBlocks.contains(block.id))
            .onTapGesture(count: 2) {
                editingNote = BlockEdit(blockID: block.id, isCard: block.cardText != nil,
                                        text: block.cardText ?? block.note ?? "")
            }
            .onTapGesture {
                if NSEvent.modifierFlags.contains(.command) {
                    if selectedBlocks.contains(block.id) { selectedBlocks.remove(block.id) }
                    else { selectedBlocks.insert(block.id) }
                } else {
                    selectedBlocks = [block.id]
                }
            }
            .onDrag { NSItemProvider(object: "\(SketchDrop.blockPrefix)\(block.id.uuidString)" as NSString) }
            .onDrop(of: [.text], delegate: SketchDropTarget { payload in
                handle(payload, section: section.id, index: index)
            })
            .contextMenu { blockMenu(block) }
    }

    @ViewBuilder
    private func blockMenu(_ block: SketchBlock) -> some View {
        if let id = block.itemID, let item = store.item(id) {
            if let scene = item.effectiveScene {
                let takes = store.takes(ofScene: scene, in: projectID)
                if takes.count > 1 {
                    Menu("Swap Take") {
                        ForEach(takes) { t in
                            Button {
                                edit { store.swapSketchClip(projectID, block.id, to: t.id) }
                            } label: {
                                let star = t.isCircled == true ? "★ " : ""
                                let size = t.shotSize.map { " · \($0)" } ?? ""
                                if t.id == id { Label(star + t.displayName + size, systemImage: "checkmark") }
                                else { Text(star + t.displayName + size) }
                            }
                        }
                    }
                }
            }
            Button(item.isCircled == true ? "Uncircle Take" : "Circle Take (★)") {
                store.setCircled(item.isCircled != true, for: [id])
            }
            Button("Edit Note…") {
                editingNote = BlockEdit(blockID: block.id, isCard: false, text: block.note ?? "")
            }
            Button("Duplicate (to interlace)") { edit { store.duplicateSketchBlock(projectID, block.id) } }
            Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
        } else {
            Button("Edit Card…") {
                editingNote = BlockEdit(blockID: block.id, isCard: true, text: block.cardText ?? "")
            }
            Button("Duplicate") { edit { store.duplicateSketchBlock(projectID, block.id) } }
        }
        Divider()
        let targets = selectedBlocks.contains(block.id) ? selectedBlocks : [block.id]
        Button(targets.count > 1 ? "Remove \(targets.count) Blocks" : "Remove", role: .destructive) {
            edit { store.removeSketchBlocks(projectID, targets) }
            selectedBlocks.subtract(targets)
        }
    }

    private func endDropZone(_ section: SketchSection) -> some View {
        SketchEndZone()
            .onDrop(of: [.text], delegate: SketchDropTarget { payload in
                handle(payload, section: section.id, index: nil)
            })
    }

    private func handle(_ payload: String, section: UUID?, index: Int?) {
        if payload.hasPrefix(SketchDrop.blockPrefix) {
            guard let id = UUID(uuidString: String(payload.dropFirst(SketchDrop.blockPrefix.count))),
                  let section else { return }
            edit { store.moveSketchBlock(projectID, id, to: section, at: index) }
        } else if payload.hasPrefix(SketchDrop.itemsPrefix) {
            let ids = payload.dropFirst(SketchDrop.itemsPrefix.count)
                .split(separator: ",").compactMap { UUID(uuidString: String($0)) }
            edit { store.insertSketchClips(projectID, ids, into: section ?? selectedSectionID, at: index) }
        }
    }
}

// MARK: - Drag & drop plumbing

enum SketchDrop {
    static let blockPrefix = "vault-sketch-block:"
    static let itemsPrefix = "vault-sketch-items:"

    static func load(_ providers: [NSItemProvider], then handle: @escaping (String) -> Void) {
        guard let p = providers.first(where: { $0.canLoadObject(ofClass: NSString.self) }) else { return }
        _ = p.loadObject(ofClass: NSString.self) { obj, _ in
            guard let s = obj as? String else { return }
            DispatchQueue.main.async { handle(s) }
        }
    }
}

/// Drop onto a block = insert before it. Highlights while targeted.
private struct SketchDropTarget: DropDelegate {
    let onPayload: (String) -> Void

    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [.text]) }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        SketchDrop.load(info.itemProviders(for: [.text]), then: onPayload)
        return true
    }
}

private struct SketchEndZone: View {
    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: "plus").font(.title3)
            Text("Drop here").font(.caption2)
        }
        .foregroundStyle(Theme.textTertiary)
        .frame(width: 90, height: 96)
        .background(RoundedRectangle(cornerRadius: 6)
            .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 3])).foregroundStyle(Theme.stroke))
    }
}

// MARK: - Block

private struct SketchBlockView: View {
    let block: SketchBlock
    let item: MediaItem?
    let width: CGFloat
    let isSelected: Bool
    @State private var thumb: NSImage?

    private var sceneColor: Color {
        if let sc = item?.effectiveScene { return Color(hex: SceneColor.hex(for: sc)) ?? Theme.accent }
        return block.cardText != nil ? Theme.textTertiary : Theme.stroke
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            sceneColor.frame(height: 4)
            if let item {
                ZStack(alignment: .topTrailing) {
                    Group {
                        if let thumb { Image(nsImage: thumb).resizable().scaledToFill() }
                        else { ShimmerView() }
                    }
                    .frame(width: width, height: 52).clipped()
                    if item.isCircled == true {
                        Image(systemName: "star.fill").font(.system(size: 10))
                            .foregroundStyle(Theme.accent).padding(4)
                            .shadow(radius: 2)
                    }
                }
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Text(label(item)).font(.caption.weight(.semibold)).lineLimit(1)
                        if let size = item.shotSize {
                            Text(size).font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.textSecondary)
                        }
                    }
                    Text(block.note ?? item.formattedDuration ?? "")
                        .font(.caption2).foregroundStyle(Theme.textTertiary).lineLimit(1)
                }
                .padding(.horizontal, 5).padding(.vertical, 3)
            } else if let text = block.cardText {
                VStack(alignment: .leading, spacing: 2) {
                    Label("Card", systemImage: "text.rectangle").font(.caption2).foregroundStyle(Theme.textTertiary)
                    Text(text).font(.caption.weight(.semibold)).lineLimit(3)
                    if let note = block.note { Text(note).font(.caption2).foregroundStyle(Theme.textTertiary) }
                }
                .padding(6)
                .frame(width: width, height: 88, alignment: .topLeading)
            } else {
                // The clip was removed from the library.
                Text("Missing clip").font(.caption).foregroundStyle(Theme.textTertiary)
                    .frame(width: width, height: 88)
            }
        }
        .frame(width: width, alignment: .leading)
        .foregroundStyle(Theme.textPrimary)
        .background(RoundedRectangle(cornerRadius: 6).fill(Theme.surfaceRaised))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6)
            .strokeBorder(isSelected ? Theme.accent : (block.cardText != nil ? Theme.stroke : .clear),
                          style: StrokeStyle(lineWidth: isSelected ? 2 : 1, dash: block.cardText != nil && !isSelected ? [4, 3] : [])))
        .help(helpText)
        .task(id: item?.id) {
            if let item { thumb = await ThumbnailService.shared.thumbnail(for: item) }
        }
    }

    private func label(_ item: MediaItem) -> String {
        if let ins = item.insert { return "\(ins.scene) INS" + (ins.name.isEmpty ? "" : " · \(ins.name)") }
        return item.displayName
    }

    private var helpText: String {
        var parts: [String] = []
        if let item { parts.append(item.displayName); parts.append(item.filename) }
        if let note = block.note { parts.append(note) }
        parts.append("Double-click for a note · drag to move · right-click to swap take · ⌘⌫ removes")
        return parts.joined(separator: "\n")
    }
}

// MARK: - Bin

private struct SketchBin: View {
    @EnvironmentObject private var store: LibraryStore
    let projectID: UUID
    let onAdd: ([UUID]) -> Void

    @State private var circledOnly = false
    @State private var sceneFilter = ""        // "" = all
    @State private var sizeFilter = ""         // "" = all
    @State private var locationFilter = ""     // "" = all
    @State private var search = ""
    @State private var selection: [UUID] = []  // in click order

    private var clips: [MediaItem] {
        store.sortedBySceneTake(store.items(inProject: projectID).filter { $0.kind == .video })
            .filter { !circledOnly || $0.isCircled == true }
            .filter { sceneFilter.isEmpty || $0.effectiveScene == sceneFilter }
            .filter { sizeFilter.isEmpty || $0.shotSize == sizeFilter }
            .filter { locationFilter.isEmpty || $0.effectiveLocation == locationFilter }
            .filter {
                search.isEmpty || $0.displayName.localizedCaseInsensitiveContains(search)
                    || $0.filename.localizedCaseInsensitiveContains(search)
            }
    }

    private var groups: [(title: String, items: [MediaItem])] {
        var out: [(title: String, items: [MediaItem])] = []
        for item in clips {
            let title = item.effectiveScene.map { "Scene \($0)" }
                ?? (item.isRoomTone ? "Room Tone" : item.isNoSlate ? "No Slate" : "Other")
            if let i = out.firstIndex(where: { $0.title == title }) { out[i].items.append(item) }
            else { out.append((title, [item])) }
        }
        return out
    }

    private var usage: [UUID: Int] {
        var counts: [UUID: Int] = [:]
        for id in store.sketch(for: projectID).clipOrder { counts[id, default: 0] += 1 }
        return counts
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                TextField("Search clips", text: $search).textFieldStyle(.roundedBorder)
                HStack(spacing: 6) {
                    Picker("", selection: $sceneFilter) {
                        Text("All scenes").tag("")
                        ForEach(store.scenes(in: projectID), id: \.self) { Text("Scene \($0)").tag($0) }
                    }
                    .labelsHidden()
                    Picker("", selection: $sizeFilter) {
                        Text("All sizes").tag("")
                        ForEach(store.shotSizes(for: projectID), id: \.self) { Text($0).tag($0) }
                    }
                    .labelsHidden()
                }
                if !store.locations(for: projectID).isEmpty {
                    Picker("", selection: $locationFilter) {
                        Text("All locations").tag("")
                        ForEach(store.locations(for: projectID), id: \.self) { Text("📍 \($0)").tag($0) }
                    }
                    .labelsHidden()
                }
                Toggle("★ Circled takes only", isOn: $circledOnly).toggleStyle(.checkbox).font(.caption)
            }
            .padding(10)
            .background(Theme.surfaceRaised)

            List {
                ForEach(groups, id: \.title) { group in
                    Section {
                        ForEach(group.items) { item in binRow(item) }
                    } header: {
                        Text(group.title).font(.caption.weight(.semibold))
                            .foregroundStyle(group.title.hasPrefix("Scene ")
                                ? (Color(hex: SceneColor.hex(for: String(group.title.dropFirst(6)))) ?? Theme.textSecondary)
                                : Theme.textSecondary)
                    }
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)

            HStack {
                Text(selection.isEmpty ? "Drag clips into the sketch" : "\(selection.count) selected")
                    .font(.caption).foregroundStyle(Theme.textTertiary)
                Spacer()
                Button("Add") { onAdd(selection); selection = [] }
                    .buttonStyle(.borderedProminent).tint(Theme.accent).controlSize(.small)
                    .disabled(selection.isEmpty)
            }
            .padding(10)
            .background(Theme.surfaceRaised)
        }
        .background(Theme.surface)
    }

    private func binRow(_ item: MediaItem) -> some View {
        let selected = selection.contains(item.id)
        let used = usage[item.id] ?? 0
        return HStack(spacing: 8) {
            BinThumb(item: item)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(item.insert.map { "Insert — \($0.name)" } ?? item.displayName)
                        .font(.caption.weight(.medium)).lineLimit(1)
                    if let size = item.shotSize {
                        Text(size).font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.accent)
                    }
                }
                Text(item.formattedDuration ?? item.filename).font(.caption2).foregroundStyle(Theme.textTertiary)
            }
            Spacer(minLength: 0)
            if used > 0 {
                Text(used > 1 ? "×\(used)" : "in sketch").font(.caption2).foregroundStyle(Theme.online)
            }
            Button {
                store.setCircled(item.isCircled != true, for: [item.id])
            } label: {
                Image(systemName: item.isCircled == true ? "star.fill" : "star")
                    .foregroundStyle(item.isCircled == true ? Theme.accent : Theme.textTertiary)
            }
            .buttonStyle(.plain)
            .help(item.isCircled == true ? "Circled take — click to uncircle" : "Circle this take (keeper)")
        }
        .padding(.vertical, 2)
        .padding(.horizontal, 4)
        .background(RoundedRectangle(cornerRadius: 4).fill(selected ? Theme.accent.opacity(0.18) : .clear))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { onAdd([item.id]) }
        .onTapGesture {
            if NSEvent.modifierFlags.contains(.command) {
                if let i = selection.firstIndex(of: item.id) { selection.remove(at: i) } else { selection.append(item.id) }
            } else {
                selection = [item.id]
            }
        }
        .onDrag {
            let ids = selection.contains(item.id) ? selection : [item.id]
            return NSItemProvider(object: (SketchDrop.itemsPrefix + ids.map(\.uuidString).joined(separator: ",")) as NSString)
        }
        .help("Double-click to add · drag into the sketch · ⌘-click to pick several")
    }
}

private struct BinThumb: View {
    let item: MediaItem
    @State private var thumb: NSImage?
    var body: some View {
        Group {
            if let thumb { Image(nsImage: thumb).resizable().scaledToFill() } else { ShimmerView() }
        }
        .frame(width: 56, height: 32)
        .clipShape(RoundedRectangle(cornerRadius: 3))
        .overlay(alignment: .top) {
            if let sc = item.effectiveScene { (Color(hex: SceneColor.hex(for: sc)) ?? .clear).frame(height: 3) }
        }
        .task(id: item.id) { thumb = await ThumbnailService.shared.thumbnail(for: item) }
    }
}

// MARK: - Sheets

struct BlockEdit: Identifiable {
    let blockID: UUID
    let isCard: Bool
    let text: String
    var id: UUID { blockID }
}

private struct BlockNoteSheet: View {
    let edit: BlockEdit
    let onSave: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(edit.isCard ? "Card" : "Note").font(.headline)
            Text(edit.isCard ? "What this placeholder stands for — a title, VO, a shot you still need."
                             : "e.g. which part to use — \"from 'I can't keep doing this'\".")
                .font(.caption).foregroundStyle(.secondary)
            TextField(edit.isCard ? "Title card" : "Note", text: $text, axis: .vertical)
                .textFieldStyle(.roundedBorder).lineLimit(2...5)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { onSave(text); dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: 380)
        .onAppear { text = edit.text }
    }
}

private struct BuildFromScenesSheet: View {
    let hasSketch: Bool
    let onBuild: (LibraryStore.SceneFill, Bool, Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var fill: LibraryStore.SceneFill = .best
    @State private var inserts = true

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Split into Scenes").font(.headline)
            Text("Makes one section per scene, in scene order. Then drag blocks wherever the cut needs them — "
                 + "across sections too.")
                .font(.caption).foregroundStyle(.secondary)
            Picker("Fill each scene with", selection: $fill) {
                ForEach(LibraryStore.SceneFill.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.radioGroup)
            Toggle("Include the scene's inserts", isOn: $inserts).disabled(fill == .empty)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                if hasSketch {
                    Button("Add Missing Scenes") { onBuild(fill, inserts, false); dismiss() }
                    Button("Replace Sketch") { onBuild(fill, inserts, true); dismiss() }
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Build") { onBuild(fill, inserts, false); dismiss() }.keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(20).frame(width: 420)
    }
}
