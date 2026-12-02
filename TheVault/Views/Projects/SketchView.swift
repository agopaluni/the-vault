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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let projectID: UUID

    @State private var selectedBlocks: Set<UUID> = []
    @State private var selectedSections: Set<UUID> = []
    @State private var confirmDeleteSections = false
    @State private var scrollTarget: UUID?
    @State private var proportional = true
    @State private var zoom: Double = 6           // points per second of footage
    @State private var showBuild = false
    @State private var showStructure = false
    @State private var editingNote: BlockEdit?
    @State private var renamingSection: UUID?
    @State private var sectionTitle = ""
    @FocusState private var canvasFocused: Bool
    @AppStorage("sketch.showBin") private var showBin = true

    private var sketch: TimelineSketch { store.sketch(for: projectID) }

    var body: some View {
        HStack(spacing: 0) {
            if showBin {
                SketchBin(projectID: projectID, onAdd: { ids in
                    edit { store.insertSketchClips(projectID, ids, into: selectedSectionID) }
                })
                .frame(width: 248)
                Rectangle().fill(Theme.stroke).frame(width: 1)
            }
            VStack(spacing: 0) {
                contextBar
                if let msg = store.exportResult {
                    NoticeLine(msg, tone: msg.hasPrefix("Couldn't") ? Theme.danger : Theme.online)
                }
                if sketch.sections.isEmpty { emptyState } else { canvas }
            }
        }
        .background(Theme.background)
        .stepActions { actions }
        // Sketch ▸ menu-bar commands (with their shortcuts) act on this sketch.
        .focusedSceneValue(\.sketchCommands, commands)
        .sheet(isPresented: $showStructure) {
            StructureSheet(projectID: projectID).environmentObject(store)
        }
        .sheet(isPresented: $showBuild) {
            BuildFromScenesSheet(hasSketch: !sketch.isEmpty,
                                 anyCircled: store.scenes(in: projectID).contains { scene in
                                     store.takes(ofScene: scene, in: projectID).contains { $0.isCircled == true } },
                                 unpicked: store.scenesWithoutCircledTake(in: projectID)) { fill, inserts, replace in
                edit { store.buildSketchFromScenes(projectID, fill: fill, includeInserts: inserts, replace: replace) }
            }
        }
        .sheet(item: $editingNote) { e in
            BlockNoteSheet(edit: e) { text in
                edit {
                    if e.isGroup { store.renameSketchGroup(projectID, e.blockID, to: text) }
                    else if e.isCard { store.setSketchCardText(projectID, e.blockID, text: text) }
                    else { store.setSketchBlockNote(projectID, e.blockID, note: text) }
                }
            }
        }
    }

    /// The section new clips go into: the one holding the selected block, else the last.
    private var selectedSectionID: UUID? {
        if let b = selectedBlocks.first, let p = sketch.path(of: b) { return sketch.sections[p.section].id }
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

    // MARK: Menu-bar commands

    private var commands: SketchCommands {
        SketchCommands(
            canDelete: !selectedBlocks.isEmpty || !selectedSections.isEmpty,
            delete: deleteSelection,
            canMove: selectedBlocks.count == 1,
            moveLeft: { moveSelectedBlock(by: -1) },
            moveRight: { moveSelectedBlock(by: 1) },
            addSection: addSectionAtTop,
            addCard: { edit { store.addSketchCard(projectID, text: "Card", into: selectedSectionID) } },
            selectAll: { selectedBlocks = Set(sketch.sections.flatMap(\.blocks).map(\.id)); canvasFocused = true },
            canGroup: !selectedBlocks.isEmpty,
            group: groupSelection,
            canUngroup: selectedBlocks.contains { sketch.block($0)?.group != nil },
            ungroup: ungroupSelection,
            toggleBin: { showBin.toggle() })
    }

    private func deleteSelection() {
        if !selectedSections.isEmpty { confirmDeleteSections = true; return }
        guard !selectedBlocks.isEmpty else { return }
        edit { store.removeSketchBlocks(projectID, selectedBlocks) }
        selectedBlocks = []
    }

    /// ⌥⌘← / ⌥⌘→: nudge the selected block one place, crossing into the
    /// neighbouring section at either end.
    private func moveSelectedBlock(by offset: Int) {
        guard selectedBlocks.count == 1, let id = selectedBlocks.first,
              let path = sketch.path(of: id) else { return }
        let sections = sketch.sections
        let si = path.section, bi = path.index
        if let ci = path.child {
            // Inside a group: move among its shots (Remove from Group takes it out).
            let groupID = sections[si].blocks[bi].id
            let count = sections[si].blocks[bi].group?.blocks.count ?? 0
            if offset < 0, ci > 0 {
                edit { store.moveSketchBlock(projectID, id, to: sections[si].id, at: ci - 1, inGroup: groupID) }
            } else if offset > 0, ci < count - 1 {
                edit { store.moveSketchBlock(projectID, id, to: sections[si].id, at: ci + 2, inGroup: groupID) }
            }
            return
        }
        if offset < 0 {
            if bi > 0 { edit { store.moveSketchBlock(projectID, id, to: sections[si].id, at: bi - 1) } }
            else if si > 0 { edit { store.moveSketchBlock(projectID, id, to: sections[si - 1].id, at: nil) } }
        } else {
            if bi < sections[si].blocks.count - 1 {
                edit { store.moveSketchBlock(projectID, id, to: sections[si].id, at: bi + 2) }
            } else if si < sections.count - 1 {
                edit { store.moveSketchBlock(projectID, id, to: sections[si + 1].id, at: 0) }
            }
        }
    }

    /// Arrow keys move the selection: ←/→ through blocks in cut order,
    /// ↑/↓ to the same position in the section above or below.
    private func moveSelection(_ direction: MoveCommandDirection) {
        // What's visible, in order: a group, then its shots when expanded.
        let order = sketch.sections.flatMap { sec in
            sec.blocks.flatMap { b in [b.id] + ((b.group?.collapsed == false) ? b.group!.blocks.map(\.id) : []) }
        }
        guard !order.isEmpty else { return }
        guard let current = selectedBlocks.first, let path = sketch.path(of: current),
              let flat = order.firstIndex(of: current) else {
            selectedBlocks = [order[0]]; return
        }
        let si = path.section, bi = path.index
        switch direction {
        case .left: selectedBlocks = [order[max(0, flat - 1)]]
        case .right: selectedBlocks = [order[min(order.count - 1, flat + 1)]]
        case .up, .down:
            var t = si + (direction == .up ? -1 : 1)
            while t >= 0, t < sketch.sections.count, sketch.sections[t].blocks.isEmpty { t += direction == .up ? -1 : 1 }
            guard t >= 0, t < sketch.sections.count else { return }
            let row = sketch.sections[t].blocks
            selectedBlocks = [row[min(bi, row.count - 1)].id]
        @unknown default: break
        }
    }

    // MARK: Header buttons — the step's own action is a new section

    private var actions: some View {
        Tray {
            TrayMenu(title: "Add", help: "Build sections from the script or the scenes, or add a card") {
                Button("Structure from Script…") { showStructure = true }
                Button("Split into Scenes…") { showBuild = true }
                Divider()
                Button("Card") { edit { store.addSketchCard(projectID, text: "Card", into: selectedSectionID) } }
            }
            KeyButton("New Section", shortcut: Shortcut("n", [.command, .shift]), role: .primary,
                      registersShortcut: false, help: "Add a section at the top of the sketch (⇧⌘N)") {
                addSectionAtTop()
            }
        }
    }

    // MARK: Context line — bin, length, more

    private var contextBar: some View {
        let all = sketch.blocks
        return ContextBar {
            Button { showBin.toggle() } label: { Image(systemName: "sidebar.left") }
                .buttonStyle(IconButtonStyle(size: 24))
                .help(showBin ? "Hide the clip bin (⌥⌘B)" : "Show the clip bin (⌥⌘B)")
                .accessibilityLabel(showBin ? "Hide Bin" : "Show Bin")
            Text("\(all.count) shot\(all.count == 1 ? "" : "s") · \(LibraryStore.timecode(store.sketchRuntime(all)))")
                .monospacedDigit().lineLimit(1)
        } trailing: {
            Picker("Block width", selection: $proportional) {
                Text("Even").tag(false)
                Text("By Length").tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().controlSize(.small).fixedSize()
            .help("Size blocks by clip length, or make them all the same width")
            if proportional {
                Slider(value: $zoom, in: 1...20).frame(width: 80).controlSize(.mini)
                    .help("Zoom")
                    .accessibilityLabel("Block zoom")
            }
            TextMenu(title: "Sketch", help: "Copy clips in order, export the shot list, or clear the sketch") {
                Button("Copy Clips in Sketch Order…") { chooseFolder() }
                    .disabled(store.isExporting || sketch.isEmpty)
                Button("Export Shot List (CSV)…") { saveShotList() }
                    .disabled(sketch.isEmpty)
                Divider()
                // Undoable (⌘Z), so no confirmation needed.
                Button("Clear Sketch", role: .destructive) { edit { store.clearSketch(projectID) } }
                    .disabled(sketch.isEmpty)
            }
        }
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
            Text("Sketch your cut").font(.headline).foregroundStyle(Theme.textSecondary)
            Text("Start from your script — The Vault lines the footage up with it and suggests the order, "
                 + "interlacing coverage in conversations. Or split into scenes, or drag clips in from the left.")
                .font(.caption).foregroundStyle(Theme.textTertiary)
                .multilineTextAlignment(.center).frame(maxWidth: 420)
            HStack(spacing: 8) {
                KeyButton("Structure from Script…", role: .standalone) { showStructure = true }
                KeyButton("Split into Scenes…", role: .standalone) { showBuild = true }
            }
            .padding(.top, 4)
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
                    // Lazy: a long sketch only builds the sections on screen.
                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(Array(sketch.sections.enumerated()), id: \.element.id) { i, section in
                            sectionView(section, index: i).id(section.id)
                        }
                    }
                    .padding(14)
                    .padding(.bottom, 40)
                }
                // Keyboard: arrows move the selection, ⌫ removes it.
                .focusable()
                .focused($canvasFocused)
                .onMoveCommand(perform: moveSelection)
                .onDeleteCommand(perform: deleteSelection)
                .onChange(of: scrollTarget) { target in
                    guard let target else { return }
                    if reduceMotion { proxy.scrollTo(target, anchor: .top) }
                    else { withAnimation(.easeOut(duration: 0.3)) { proxy.scrollTo(target, anchor: .top) } }
                    scrollTarget = nil
                }
            }
        }
        .onTapGesture { selectedBlocks = []; canvasFocused = true }
        .background(Theme.background)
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
        .buttonStyle(.quiet)
        .padding(.horizontal, 16).padding(.vertical, 6)
        .background(Theme.accent.opacity(0.08))
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.stroke).frame(height: 1) }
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
                .accessibilityLabel(isSelected ? "Deselect \(section.title)" : "Select \(section.title)")
                if renamingSection == section.id {
                    TextField("Section name", text: $sectionTitle)
                        .textFieldStyle(.roundedBorder).frame(width: 220)
                        .onSubmit {
                            edit { store.renameSketchSection(projectID, section.id, to: sectionTitle) }
                            renamingSection = nil
                        }
                } else {
                    sectionTitleView(section.title)
                        .onTapGesture(count: 2) { sectionTitle = section.title; renamingSection = section.id }
                }
                Spacer()
                Text(LibraryStore.timecode(store.sketchRuntime(section.blocks)))
                    .font(.system(size: 12).monospacedDigit()).foregroundStyle(Theme.textTertiary)
                    .help("\(section.blocks.count) shot\(section.blocks.count == 1 ? "" : "s")")
                IconMenu(systemImage: "ellipsis", label: "\(section.title) options") {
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
                }
            }

            ScrollView(.horizontal, showsIndicators: true) {
                LazyHStack(alignment: .top, spacing: 4) {
                    ForEach(Array(section.blocks.enumerated()), id: \.element.id) { bi, block in
                        if let group = block.group {
                            groupView(block, group: group, section: section, index: bi)
                        } else {
                            blockView(block, section: section, index: bi)
                        }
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

    /// "Scene 1 — INT. APARTMENT - NIGHT": the scene in the title weight, the
    /// slugline quieter beside it.
    private func sectionTitleView(_ title: String) -> some View {
        let parts = title.components(separatedBy: " — ")
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(parts[0]).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.textPrimary)
            if parts.count > 1 {
                Text(parts.dropFirst().joined(separator: " — "))
                    .font(.system(size: 11.5)).foregroundStyle(Theme.textTertiary).lineLimit(1)
            }
        }
    }

    private func blockWidth(_ block: SketchBlock) -> CGFloat {
        guard proportional else { return 130 }
        return CGFloat(min(560, max(70, store.sketchDuration(block) * zoom)))
    }

    private func blockView(_ block: SketchBlock, section: SketchSection, index: Int,
                           inGroup group: UUID? = nil) -> some View {
        SketchBlockView(block: block, item: block.itemID.flatMap { store.item($0) },
                        width: blockWidth(block), isSelected: selectedBlocks.contains(block.id))
            // One handler for single and double click, so a single click
            // selects immediately instead of waiting out the double-click interval.
            .onTapGesture {
                canvasFocused = true
                if NSApp.currentEvent?.clickCount ?? 1 >= 2 {
                    openNote(block)
                } else if NSEvent.modifierFlags.contains(.command) {
                    if selectedBlocks.contains(block.id) { selectedBlocks.remove(block.id) }
                    else { selectedBlocks.insert(block.id) }
                } else {
                    selectedBlocks = [block.id]
                }
            }
            .accessibilityAddTraits(selectedBlocks.contains(block.id) ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { selectedBlocks = [block.id] }
            .accessibilityAction(named: block.cardText != nil ? "Edit Card" : "Edit Note") { openNote(block) }
            .accessibilityAction(named: "Move Left") { selectedBlocks = [block.id]; moveSelectedBlock(by: -1) }
            .accessibilityAction(named: "Move Right") { selectedBlocks = [block.id]; moveSelectedBlock(by: 1) }
            .accessibilityAction(named: "Remove") { edit { store.removeSketchBlocks(projectID, [block.id]) } }
            .onDrag { NSItemProvider(object: "\(SketchDrop.blockPrefix)\(block.id.uuidString)" as NSString) }
            .onDrop(of: [.text], delegate: SketchDropTarget { payload in
                handle(payload, section: section.id, index: index, group: group)
            })
            .contextMenu { blockMenu(block, inGroup: group, section: section) }
    }

    private func openNote(_ block: SketchBlock) {
        editingNote = BlockEdit(blockID: block.id, isCard: block.cardText != nil,
                                text: block.cardText ?? block.note ?? "")
    }

    @ViewBuilder
    private func blockMenu(_ block: SketchBlock, inGroup group: UUID? = nil, section: SketchSection? = nil) -> some View {
        if selectedBlocks.contains(block.id), selectedBlocks.count > 1 {
            Button("Group \(selectedBlocks.count) Blocks…") { groupSelection() }
        } else if group == nil {
            Button("Make Group…") { selectedBlocks = [block.id]; groupSelection() }
        }
        if let group, let section {
            Button("Remove from Group") {
                // Out of the group, landing just after it.
                let after = section.blocks.firstIndex { $0.id == group }.map { $0 + 1 }
                edit { store.moveSketchBlock(projectID, block.id, to: section.id, at: after) }
            }
        }
        Divider()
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
        Button("Move Left") { selectedBlocks = [block.id]; moveSelectedBlock(by: -1) }
        Button("Move Right") { selectedBlocks = [block.id]; moveSelectedBlock(by: 1) }
        if sketch.sections.count > 1 {
            Menu("Move to Section") {
                ForEach(sketch.sections) { sec in
                    Button(sec.title) { edit { store.moveSketchBlock(projectID, block.id, to: sec.id, at: nil) } }
                }
            }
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

    private func handle(_ payload: String, section: UUID?, index: Int?, group: UUID? = nil) {
        if payload.hasPrefix(SketchDrop.blockPrefix) {
            guard let id = UUID(uuidString: String(payload.dropFirst(SketchDrop.blockPrefix.count))),
                  let section else { return }
            edit { store.moveSketchBlock(projectID, id, to: section, at: index, inGroup: group) }
        } else if payload.hasPrefix(SketchDrop.itemsPrefix) {
            let ids = payload.dropFirst(SketchDrop.itemsPrefix.count)
                .split(separator: ",").compactMap { UUID(uuidString: String($0)) }
            edit { store.insertSketchClips(projectID, ids, into: section ?? selectedSectionID, at: index, inGroup: group) }
        }
    }

    // MARK: Groups

    /// A named run of shots ("Convo — Maya / Jai OTS"). Expanded, its shots sit
    /// in a tinted container and take drops like a section; collapsed, it reads
    /// as one block with a strip of its shots' scene colours.
    @ViewBuilder
    private func groupView(_ block: SketchBlock, group: SketchGroup, section: SketchSection, index: Int) -> some View {
        let selected = selectedBlocks.contains(block.id)
        let runtime = LibraryStore.timecode(store.sketchDuration(block))
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Button {
                    edit { store.setSketchGroupCollapsed(projectID, block.id, !group.collapsed) }
                } label: {
                    Image(systemName: group.collapsed ? "chevron.right" : "chevron.down")
                        .font(.caption.weight(.bold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.textSecondary)
                .help(group.collapsed ? "Expand group" : "Collapse group")
                .accessibilityLabel(group.collapsed ? "Expand \(group.title)" : "Collapse \(group.title)")

                Image(systemName: "square.stack.3d.up").font(.caption).foregroundStyle(Theme.accent)
                    .accessibilityHidden(true)
                Text(group.title).font(.caption.weight(.semibold)).foregroundStyle(Theme.textPrimary).lineLimit(1)
                Text("\(group.blocks.count) · \(runtime)").font(.caption2.monospacedDigit())
                    .foregroundStyle(Theme.textTertiary)
            }
            .padding(.horizontal, 6).padding(.top, 4)
            .contentShape(Rectangle())
            .onTapGesture {
                canvasFocused = true
                if NSApp.currentEvent?.clickCount ?? 1 >= 2 { renameGroup(block) }
                else if NSEvent.modifierFlags.contains(.command) {
                    if selected { selectedBlocks.remove(block.id) } else { selectedBlocks.insert(block.id) }
                } else { selectedBlocks = [block.id] }
            }
            .onDrag { NSItemProvider(object: "\(SketchDrop.blockPrefix)\(block.id.uuidString)" as NSString) }

            if group.collapsed {
                // One block standing for the run: a strip of each shot's scene colour.
                HStack(spacing: 2) {
                    ForEach(group.blocks) { child in
                        (child.itemID.flatMap { store.item($0)?.effectiveScene }
                            .flatMap { Color(hex: SceneColor.hex(for: $0)) } ?? Theme.textTertiary)
                            .frame(height: 6)
                            .clipShape(RoundedRectangle(cornerRadius: 2))
                    }
                }
                .frame(width: 150)
                .padding(.horizontal, 6).padding(.bottom, 6)
                .accessibilityHidden(true)
            } else {
                HStack(alignment: .top, spacing: 4) {
                    ForEach(Array(group.blocks.enumerated()), id: \.element.id) { ci, child in
                        blockView(child, section: section, index: ci, inGroup: block.id)
                    }
                    SketchEndZone(compact: true)
                        .onDrop(of: [.text], delegate: SketchDropTarget { payload in
                            handle(payload, section: section.id, index: nil, group: block.id)
                        })
                }
                .padding(.horizontal, 4).padding(.bottom, 4)
            }
        }
        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.accent.opacity(selected ? 0.16 : 0.06)))
        .overlay(RoundedRectangle(cornerRadius: 8)
            .strokeBorder(selected ? Theme.accent : Theme.accent.opacity(0.35), lineWidth: selected ? 2 : 1))
        // Dropping on the group's frame (not a shot inside it) places before the group.
        .onDrop(of: [.text], delegate: SketchDropTarget { payload in
            handle(payload, section: section.id, index: index)
        })
        .contextMenu { groupMenu(block, group: group) }
        .accessibilityElement(children: group.collapsed ? .ignore : .contain)
        .accessibilityLabel("Group \(group.title), \(group.blocks.count) shots, \(runtime)\(group.collapsed ? ", collapsed" : "")")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(named: group.collapsed ? "Expand" : "Collapse") {
            edit { store.setSketchGroupCollapsed(projectID, block.id, !group.collapsed) }
        }
        .accessibilityAction(named: "Rename") { renameGroup(block) }
        .accessibilityAction(named: "Ungroup") { edit { store.ungroupSketchBlock(projectID, block.id) } }
    }

    @ViewBuilder
    private func groupMenu(_ block: SketchBlock, group: SketchGroup) -> some View {
        Button("Rename Group…") { renameGroup(block) }
        Button(group.collapsed ? "Expand" : "Collapse") {
            edit { store.setSketchGroupCollapsed(projectID, block.id, !group.collapsed) }
        }
        Button("Ungroup") { edit { store.ungroupSketchBlock(projectID, block.id) } }
        Divider()
        Button("Duplicate Group") { edit { store.duplicateSketchBlock(projectID, block.id) } }
        Button("Move Left") { selectedBlocks = [block.id]; moveSelectedBlock(by: -1) }
        Button("Move Right") { selectedBlocks = [block.id]; moveSelectedBlock(by: 1) }
        if sketch.sections.count > 1 {
            Menu("Move to Section") {
                ForEach(sketch.sections) { sec in
                    Button(sec.title) { edit { store.moveSketchBlock(projectID, block.id, to: sec.id, at: nil) } }
                }
            }
        }
        Divider()
        Button("Delete Group and Its Shots", role: .destructive) {
            edit { store.removeSketchBlocks(projectID, [block.id]) }
            selectedBlocks.remove(block.id)
        }
    }

    private func renameGroup(_ block: SketchBlock) {
        editingNote = BlockEdit(blockID: block.id, isCard: false, text: block.group?.title ?? "", isGroup: true)
    }

    /// ⌘G: bind the selected blocks into a group and name it.
    private func groupSelection() {
        guard !selectedBlocks.isEmpty else { return }
        var newID: UUID?
        edit { newID = store.groupSketchBlocks(projectID, selectedBlocks, title: "Group") }
        guard let id = newID, let block = sketch.block(id) else { return }
        selectedBlocks = [id]
        renameGroup(block)
    }

    /// ⇧⌘G: break the selected group(s) back into shots.
    private func ungroupSelection() {
        let groups = selectedBlocks.filter { sketch.block($0)?.group != nil }
        guard !groups.isEmpty else { return }
        edit { for g in groups { store.ungroupSketchBlock(projectID, g) } }
        selectedBlocks = []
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
    var compact = false

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: "plus").font(compact ? .body : .title3)
            if !compact { Text("Drop here").font(.caption2) }
        }
        .foregroundStyle(Theme.textTertiary)
        .frame(width: compact ? 36 : 90, height: 96)
        .accessibilityHidden(true)
        .background(RoundedRectangle(cornerRadius: 6)
            .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 3])).foregroundStyle(Theme.stroke))
    }
}

// MARK: - Block

private struct SketchBlockView: View {
    @ObservedObject private var accessEpoch = AccessEpoch.shared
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
                        Image(systemName: "star.fill").font(.system(size: 11))
                            .foregroundStyle(Theme.accent).padding(4)
                            .shadow(radius: 2)
                    }
                }
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Text(label(item)).font(.caption.weight(.semibold)).lineLimit(1)
                        if let size = item.shotSize {
                            Text(size).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.textSecondary)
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
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .task(id: "\(item?.id.uuidString ?? "")|\(accessEpoch.value)") {
            if let item { thumb = await ThumbnailService.shared.thumbnail(for: item) }
        }
    }

    private func label(_ item: MediaItem) -> String {
        if let ins = item.insert { return "\(ins.scene) INS" + (ins.name.isEmpty ? "" : " · \(ins.name)") }
        return item.displayName
    }

    private var accessibilityText: String {
        var parts: [String] = []
        if let item {
            parts.append(label(item))
            if let size = item.shotSize { parts.append(ShotSize.longName(size) ?? size) }
            if item.isCircled == true { parts.append("circled") }
            if let d = item.formattedDuration { parts.append(d) }
        } else if let text = block.cardText {
            parts.append("Card: \(text)")
        } else {
            parts.append("Missing clip")
        }
        if let note = block.note { parts.append("Note: \(note)") }
        return parts.joined(separator: ", ")
    }

    private var helpText: String {
        var parts: [String] = []
        if let item { parts.append(item.displayName); parts.append(item.filename) }
        if let note = block.note { parts.append(note) }
        parts.append("Double-click for a note · drag or ⌥⌘←/→ to move · right-click to swap take · ⌫ removes")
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
    @State private var selection: Set<UUID> = []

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

    private static func groups(_ clips: [MediaItem]) -> [(title: String, items: [MediaItem])] {
        var out: [(title: String, items: [MediaItem])] = []
        for item in clips {
            let title = item.effectiveScene.map { "Scene \($0)" }
                ?? (item.isRoomTone ? "Room Tone" : item.isNoSlate ? "No Slate" : "Other")
            if let i = out.firstIndex(where: { $0.title == title }) { out[i].items.append(item) }
            else { out.append((title, [item])) }
        }
        return out
    }

    var body: some View {
        // Computed once per render (previously the usage counts were rebuilt
        // from the whole sketch for every row).
        let clips = self.clips
        let groups = Self.groups(clips)
        var usage: [UUID: Int] = [:]
        for id in store.sketch(for: projectID).clipOrder { usage[id, default: 0] += 1 }
        let ordered = clips.map(\.id)

        return VStack(spacing: 0) {
            filters
            List(selection: $selection) {
                ForEach(groups, id: \.title) { group in
                    Section {
                        ForEach(group.items) { item in binRow(item, used: usage[item.id] ?? 0, ordered: ordered) }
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
            // Double-click or Return adds; right-click acts on the selection.
            .contextMenu(forSelectionType: UUID.self) { ids in
                Button(ids.count > 1 ? "Add \(ids.count) Clips to Sketch" : "Add to Sketch") {
                    onAdd(ordered.filter(ids.contains))
                }
                let allCircled = ids.allSatisfy { store.item($0)?.isCircled == true }
                Button(allCircled ? "Uncircle" : "Circle (★)") { store.setCircled(!allCircled, for: ids) }
            } primaryAction: { ids in
                onAdd(ordered.filter(ids.contains))
            }

            HStack {
                Text(selection.isEmpty ? "Drag clips into the sketch" : "\(selection.count) selected")
                    .font(.caption).foregroundStyle(Theme.textTertiary)
                Spacer()
                if !selection.isEmpty {
                    KeyButton("Add to Sketch", shortcut: Shortcut(.return, []), role: .standalone,
                              registersShortcut: false) {
                        onAdd(ordered.filter(selection.contains)); selection = []
                    }
                }
            }
            .padding(.horizontal, 12).frame(height: 44)
            .overlay(alignment: .top) { Rectangle().fill(Theme.stroke).frame(height: 1) }
        }
        .background(Theme.background)
    }

    private var activeFilters: [String] {
        [sceneFilter.isEmpty ? nil : "Scene \(sceneFilter)", sizeFilter.isEmpty ? nil : sizeFilter,
         locationFilter.isEmpty ? nil : locationFilter, circledOnly ? "Circled" : nil].compactMap { $0 }
    }

    /// One search field; scene, size, location and circled live behind its filter button.
    private var filters: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(Theme.textTertiary)
                    TextField("Find a take", text: $search).textFieldStyle(.plain).font(.system(size: 12))
                }
                .padding(.horizontal, 8).frame(height: 26)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.well))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Theme.wellStroke))

                IconMenu(systemImage: activeFilters.isEmpty
                         ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill",
                         label: "Filter clips") {
                    Toggle("Circled Takes Only", isOn: $circledOnly)
                    Divider()
                    Picker("Scene", selection: $sceneFilter) {
                        Text("All Scenes").tag("")
                        ForEach(store.scenes(in: projectID), id: \.self) { Text("Scene \($0)").tag($0) }
                    }
                    Picker("Shot Size", selection: $sizeFilter) {
                        Text("All Sizes").tag("")
                        ForEach(store.shotSizes(for: projectID), id: \.self) { Text($0).tag($0) }
                    }
                    if !store.locations(for: projectID).isEmpty {
                        Picker("Location", selection: $locationFilter) {
                            Text("All Locations").tag("")
                            ForEach(store.locations(for: projectID), id: \.self) { Text($0).tag($0) }
                        }
                    }
                }
            }
            if !activeFilters.isEmpty {
                HStack(spacing: 6) {
                    Text(activeFilters.joined(separator: " · ")).font(.caption).foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Button("Clear") {
                        circledOnly = false; sceneFilter = ""; sizeFilter = ""; locationFilter = ""
                    }
                    .buttonStyle(.quiet)
                }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
    }

    private func binRow(_ item: MediaItem, used: Int, ordered: [UUID]) -> some View {
        HStack(spacing: 8) {
            BinThumb(item: item).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(item.insert.map { "Insert — \($0.name)" } ?? item.displayName)
                        .font(.caption.weight(.medium)).lineLimit(1)
                        .foregroundStyle(Theme.textPrimary)   // sidebar lists dim uncoloured text
                    if let size = item.shotSize {
                        Text(size).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.textPrimary)
                    }
                }
                Text(item.formattedDuration ?? item.filename).font(.caption2).foregroundStyle(Theme.textTertiary)
            }
            Spacer(minLength: 0)
            if used > 0 {
                HStack(spacing: 3) {
                    Circle().fill(Theme.online).frame(width: 6, height: 6)
                    if used > 1 { Text("×\(used)").font(.caption2.monospacedDigit()).foregroundStyle(Theme.online) }
                }
                .help(used > 1 ? "In the sketch \(used) times" : "In the sketch")
                .accessibilityLabel(used > 1 ? "In the sketch \(used) times" : "In the sketch")
            }
            Button {
                store.setCircled(item.isCircled != true, for: [item.id])
            } label: {
                Image(systemName: item.isCircled == true ? "star.fill" : "star")
                    .foregroundStyle(item.isCircled == true ? Theme.accent : Theme.textTertiary)
            }
            .buttonStyle(IconButtonStyle(size: 20))
            .help(item.isCircled == true ? "Circled take — click to uncircle" : "Circle this take (keeper)")
            .accessibilityLabel(item.isCircled == true ? "Uncircle \(item.displayName)" : "Circle \(item.displayName)")
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .onDrag {
            let ids = selection.contains(item.id) ? ordered.filter(selection.contains) : [item.id]
            return NSItemProvider(object: (SketchDrop.itemsPrefix + ids.map(\.uuidString).joined(separator: ",")) as NSString)
        }
        .help("Double-click to add · drag into the sketch · ⌘-click to pick several")
    }
}

private struct BinThumb: View {
    @ObservedObject private var accessEpoch = AccessEpoch.shared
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
        .task(id: "\(item.id)|\(accessEpoch.value)") { thumb = await ThumbnailService.shared.thumbnail(for: item) }
    }
}

// MARK: - Sheets

struct BlockEdit: Identifiable {
    let blockID: UUID
    let isCard: Bool
    let text: String
    var isGroup = false
    var id: UUID { blockID }
}

private struct BlockNoteSheet: View {
    let edit: BlockEdit
    let onSave: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(edit.isGroup ? "Group Name" : edit.isCard ? "Card" : "Note").font(.headline)
            Text(edit.isGroup ? "What these shots are together — a conversation, an establishing run."
                 : edit.isCard ? "What this placeholder stands for — a title, VO, a shot you still need."
                 : "e.g. which part to use — \"from 'I can't keep doing this'\".")
                .font(.caption).foregroundStyle(.secondary)
            TextField(edit.isGroup ? "Convo — Maya / Jai OTS" : edit.isCard ? "Title card" : "Note",
                      text: $text, axis: .vertical)
                .textFieldStyle(.roundedBorder).lineLimit(edit.isGroup ? 1...2 : 2...5)
            if edit.isGroup {
                HStack(spacing: 6) {
                    ForEach(["Convo", "Establishing", "B-roll", "Montage", "Coverage"], id: \.self) { name in
                        Button(name) { text = name }.buttonStyle(.bordered).controlSize(.small)
                    }
                }
            }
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
    let anyCircled: Bool
    /// Scenes with takes but none circled.
    let unpicked: [String]
    let onBuild: (LibraryStore.SceneFill, Bool, Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    /// The last choice; until there is one, circled-only once anything is circled.
    @AppStorage("sketch.sceneFill") private var fillRaw = ""
    @State private var inserts = true

    private var fill: LibraryStore.SceneFill {
        LibraryStore.SceneFill(rawValue: fillRaw) ?? (anyCircled ? .circledOnly : .best)
    }
    private var fillBinding: Binding<LibraryStore.SceneFill> {
        Binding(get: { fill }, set: { fillRaw = $0.rawValue })
    }

    /// What "Circled takes only" leaves out, or nil when nothing is.
    private var leftOutNote: String? {
        guard fill == .circledOnly, !unpicked.isEmpty else { return nil }
        if !anyCircled { return "No takes are circled yet. Pick them in Selects (⌘3) first, or choose another option." }
        let shown = unpicked.prefix(8).joined(separator: ", ")
        let more = unpicked.count > 8 ? " and \(unpicked.count - 8) more" : ""
        return "Left out, nothing circled yet: \(shown)\(more). Add them later with Add Missing Scenes."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Split into Scenes").font(.headline)
            Text("Makes one section per scene, in scene order. Then drag blocks wherever the cut needs them — "
                 + "across sections too.")
                .font(.caption).foregroundStyle(.secondary)
            Picker("Fill each scene with", selection: fillBinding) {
                ForEach(LibraryStore.SceneFill.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.radioGroup)
            if let note = leftOutNote {
                Text(note).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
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

// MARK: - Sketch ▸ menu commands

/// What the Sketch menu in the menu bar can do to the sketch on screen.
struct SketchCommands {
    let canDelete: Bool
    let delete: () -> Void
    let canMove: Bool
    let moveLeft: () -> Void
    let moveRight: () -> Void
    let addSection: () -> Void
    let addCard: () -> Void
    let selectAll: () -> Void
    let canGroup: Bool
    let group: () -> Void
    let canUngroup: Bool
    let ungroup: () -> Void
    let toggleBin: () -> Void
}

private struct SketchCommandsKey: FocusedValueKey { typealias Value = SketchCommands }

extension FocusedValues {
    var sketchCommands: SketchCommands? {
        get { self[SketchCommandsKey.self] }
        set { self[SketchCommandsKey.self] = newValue }
    }
}
