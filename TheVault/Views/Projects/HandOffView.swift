//
//  HandOffView.swift
//  The Vault
//
//  Step 4: give the logged project to the editor. One obvious action — save a
//  file your NLE opens (bins per scene, clips named 1B T1, circled takes
//  marked, real source timecode) — with copies and shot lists as the
//  secondary routes. Nothing here moves or renames the originals.
//

import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct HandOffView: View {
    @EnvironmentObject private var store: LibraryStore
    let projectID: UUID
    /// Jump to the Log step (for clips that still need review).
    var openLog: () -> Void = {}

    @AppStorage("handOff.editor") private var editorRaw = EditorFormat.premiere.rawValue
    @AppStorage("handOff.app") private var appRaw = ""
    @AppStorage("handOff.scope") private var scopeRaw = HandOffScope.keepers.rawValue
    @AppStorage("handOff.includeSketch") private var includeSketch = true
    @AppStorage("handOff.sceneTimelines") private var sceneTimelines = true

    /// Premiere and Resolve open the same file, but people choose by app.
    private enum EditorApp: String, CaseIterable, Identifiable {
        case premiere, resolve, finalCut
        var id: String { rawValue }
        var title: String {
            switch self {
            case .premiere: return "Premiere Pro"
            case .resolve: return "DaVinci Resolve"
            case .finalCut: return "Final Cut Pro"
            }
        }
        var format: EditorFormat { self == .finalCut ? .finalCut : .premiere }
        var howToOpen: String {
            switch self {
            case .premiere: return "Open it with File ▸ Import. It arrives as one bin holding the scene bins and timelines."
            case .resolve: return "Open it with File ▸ Import ▸ Timeline and pick a timeline under Import Timeline. Resolve takes one per import, so import again for each scene."
            case .finalCut: return "Open it with File ▸ Import ▸ XML. Scenes become keyword collections; timelines become projects."
            }
        }
    }

    private var app: EditorApp {
        EditorApp(rawValue: appRaw) ?? (editorRaw == EditorFormat.finalCut.rawValue ? .finalCut : .premiere)
    }
    private var appBinding: Binding<EditorApp> {
        Binding(get: { app }, set: { appRaw = $0.rawValue; editorRaw = $0.format.rawValue })
    }
    private var editor: EditorFormat { app.format }
    private var scope: HandOffScope { HandOffScope(rawValue: scopeRaw) ?? .keepers }
    private var project: Project? { store.project(projectID) }
    private var isFilm: Bool { project?.type == .film }

    var body: some View {
        let all = store.items(inProject: projectID).filter { $0.kind == .video }
        let chosen = store.handOffItems(projectID, scope: scope)
        let sketch = store.sketch(for: projectID)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Hand off to your editor")
                        .font(.system(size: 20, weight: .semibold)).foregroundStyle(Theme.textPrimary)
                    Text("Bins for every scene, takes named like 1B T1, circled takes marked, real timecode. "
                         + "Your footage isn't copied.")
                        .font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.bottom, 28)

                if all.isEmpty {
                    Text("Add clips in Footage first. There's nothing to hand off yet.")
                        .foregroundStyle(Theme.textSecondary)
                } else {
                    form(all: all, chosen: chosen, sketch: sketch)
                    other(sketch: sketch)
                }
                status.padding(.top, 20)
            }
            .padding(.horizontal, 24).padding(.top, 40).padding(.bottom, 60)
            .frame(maxWidth: 600, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.background)
        .stepActions {
            if !all.isEmpty {
                Tray {
                    KeyButton("Save for \(app.title)…", shortcut: Shortcut("s", [.command, .shift]), role: .primary,
                              help: "Save a file \(app.title) opens (⇧⌘S)") {
                        save(chosen: chosen, sketch: sketch)
                    }
                    .disabled(store.isExporting || (chosen.isEmpty && (sketch.isEmpty || !includeSketch)))
                }
            }
        }
    }

    // MARK: Form

    private func form(all: [MediaItem], chosen: [MediaItem], sketch: TimelineSketch) -> some View {
        let ng = all.filter(\.isNG).count
        let circled = all.filter { $0.isCircled == true }.count
        let review = all.filter { !$0.isNG && ($0.effectiveSlateStatus == .needsReview || $0.effectiveSlateStatus == nil) }.count
        return VStack(alignment: .leading, spacing: 18) {
            field("Editor", note: app.howToOpen) {
                Picker("Editor", selection: appBinding) {
                    ForEach(EditorApp.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().controlSize(.small).fixedSize()
            }
            field("Include", note: countLine(chosen: chosen.count, circled: circled, ng: ng)) {
                Picker("Include", selection: $scopeRaw) {
                    Text("Everything but NG").tag(HandOffScope.keepers.rawValue)
                    Text("Circled only").tag(HandOffScope.circled.rawValue)
                }
                .pickerStyle(.segmented).labelsHidden().controlSize(.small).fixedSize()
            }
            if scope == .circled, circled == 0 {
                field("") {
                    Text("No takes are circled yet. Circle keepers in Log (⌘K), or include everything.")
                        .font(.system(size: 12.5)).foregroundStyle(Theme.warning)
                }
            }
            if isFilm, review > 0 {
                field("") {
                    HStack(spacing: 6) {
                        Text("\(review) clip\(review == 1 ? "" : "s") still need\(review == 1 ? "s" : "") your eye; "
                             + "they'll go in a Needs Review bin.")
                            .font(.system(size: 12.5)).foregroundStyle(Theme.warning)
                        Button("Review in Log") { openLog() }.buttonStyle(.quiet)
                    }
                }
            }
            if isFilm {
                field("Timelines") {
                    Toggle("A timeline for each scene", isOn: $sceneTimelines)
                        .toggleStyle(.checkbox)
                        .help("Adds a sequence per scene: Scene 1 holds 1A, 1B, 1B2… with their takes in order, in a Scene Timelines bin")
                }
            }
            field(isFilm ? "" : "Timelines") {
                Toggle("Add the Sketch as a sequence", isOn: $includeSketch)
                    .toggleStyle(.checkbox)
                    .disabled(sketch.isEmpty)
                    .help(sketch.isEmpty ? "Your Sketch is empty. Block out the cut in the Sketch step first."
                                         : "Adds the Sketch, in order, as a sequence with section markers")
            }
        }
    }

    private func field<Content: View>(_ label: String, note: String? = nil,
                                      @ViewBuilder _ content: () -> Content) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 18) {
            Text(label).font(.system(size: 12.5)).foregroundStyle(Theme.textTertiary)
                .frame(width: 90, alignment: .leading)
            VStack(alignment: .leading, spacing: 6) {
                content()
                if let note { Text(note).font(.system(size: 11.5).monospacedDigit()).foregroundStyle(Theme.textTertiary) }
            }
        }
    }

    private func countLine(chosen: Int, circled: Int, ng: Int) -> String {
        var parts = ["\(chosen) clip\(chosen == 1 ? "" : "s")"]
        if scope == .keepers, circled > 0 { parts.append("\(circled) circled") }
        if ng > 0 { parts.append("\(ng) NG left out") }
        return parts.joined(separator: " · ")
    }

    // MARK: Other ways

    private func other(sketch: TimelineSketch) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Other ways").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.textTertiary)
                .padding(.top, 18).padding(.bottom, 4)
            otherRow("Copy renamed files", detail: "Every clip as 1B_T1.mov, RoomTone_Kitchen.mov… with a SlateLog.csv",
                     action: "Copy…") {
                chooseFolder(message: "Choose a folder for renamed copies. Your original files are not changed.") {
                    store.exportRenamedCopies(projectID, to: $0)
                }
            }
            otherRow("Copy the Sketch in order", detail: "Numbered copies (001_1E_T2.mov…) that sort into cut order",
                     action: "Copy…", disabled: sketch.isEmpty) {
                chooseFolder(message: "Choose a folder for the Sketch's clips in order. Originals are not changed.") {
                    store.copySketchInOrder(projectID, to: $0)
                }
            }
            otherRow("Shot list", detail: "The Sketch as a CSV: scene, take, shot size, location and notes",
                     action: "Save…", disabled: sketch.isEmpty) {
                saveShotList()
            }
            HStack(spacing: 18) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Drag into your editor").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.textPrimary)
                    Text("Drop the Sketch's clips straight into a bin or timeline, in order")
                        .font(.system(size: 12)).foregroundStyle(Theme.textTertiary)
                }
                Spacer(minLength: 12)
                Label("Drag", systemImage: "line.3.horizontal")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(sketch.clipOrder.isEmpty ? Theme.textTertiary : Theme.textPrimary)
                    .padding(.horizontal, 9).frame(height: 24)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.surfaceRaised))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Theme.stroke))
                    .onHover { inside in (inside && !sketch.clipOrder.isEmpty ? NSCursor.openHand : NSCursor.arrow).set() }
                    .fileDragHandle { sketchURLs(sketch) }
                    .help("Drag the Sketch's clips into your editor in order")
                    .accessibilityLabel("Drag the Sketch's clips to another app")
            }
            .padding(.vertical, 11)
        }
        .padding(.top, 26)
        .overlay(alignment: .top) { Rectangle().fill(Theme.stroke).frame(height: 1).padding(.top, 8) }
    }

    private func otherRow(_ title: String, detail: String, action: String, disabled: Bool = false,
                          perform: @escaping () -> Void) -> some View {
        HStack(spacing: 18) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.textPrimary)
                Text(detail).font(.system(size: 12)).foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            Button(action, action: perform)
                .buttonStyle(.quiet)
                .disabled(disabled || store.isExporting)
        }
        .padding(.vertical, 11)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.stroke.opacity(0.5)).frame(height: 1) }
    }

    /// Unique files in first-appearance order (an editor can't take one file twice).
    private func sketchURLs(_ sketch: TimelineSketch) -> [URL] {
        var seen = Set<UUID>()
        return store.fileURLs(for: sketch.clipOrder.filter { seen.insert($0).inserted })
    }

    @ViewBuilder
    private var status: some View {
        if store.isExporting {
            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: store.exportProgress).frame(maxWidth: 320)
                Text(store.exportStatusText).font(.caption).foregroundStyle(Theme.textSecondary)
            }
        } else if let result = store.exportResult {
            let failed = result.hasPrefix("Couldn't") || result.hasPrefix("Nothing") || result.hasPrefix("The clips")
            Text(result)
                .font(.system(size: 12.5))
                .foregroundStyle(failed ? Theme.danger : Theme.online)
                .textSelection(.enabled)
        }
    }

    // MARK: Actions

    private func save(chosen: [MediaItem], sketch: TimelineSketch) {
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        let base = LibraryStore.safeComponent(project?.name ?? "Project")
        panel.nameFieldStringValue = "\(base.isEmpty ? "Project" : base).\(editor.fileExtension)"
        panel.allowedContentTypes = [UTType(filenameExtension: editor.fileExtension) ?? .xml]
        panel.message = "Save a file for \(app.title). Your footage stays where it is."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        store.exportForEditor(projectID, format: editor, scope: scope,
                              includeSketch: includeSketch && !sketch.isEmpty,
                              sceneTimelines: isFilm && sceneTimelines, to: url)
    }

    private func saveShotList() {
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "\(LibraryStore.safeComponent(project?.name ?? "Sketch")) Shot List.csv"
        panel.allowedContentTypes = [.commaSeparatedText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try store.sketchShotListCSV(projectID).write(to: url, atomically: true, encoding: .utf8)
            store.exportResult = "Saved \(url.lastPathComponent)."
        } catch {
            store.exportResult = "Couldn't save \(url.lastPathComponent): \(error.localizedDescription)"
        }
    }

    private func chooseFolder(message: String, then: (URL) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Copy Here"
        panel.message = message
        guard panel.runModal() == .OK, let url = panel.url else { return }
        then(url)
    }
}
