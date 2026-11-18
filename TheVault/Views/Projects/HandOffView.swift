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
    @AppStorage("handOff.scope") private var scopeRaw = HandOffScope.keepers.rawValue
    @AppStorage("handOff.includeSketch") private var includeSketch = true

    private var editor: EditorFormat { EditorFormat(rawValue: editorRaw) ?? .premiere }
    private var scope: HandOffScope { HandOffScope(rawValue: scopeRaw) ?? .keepers }
    private var project: Project? { store.project(projectID) }
    private var isFilm: Bool { project?.type == .film }

    var body: some View {
        let all = store.items(inProject: projectID).filter { $0.kind == .video }
        let chosen = store.handOffItems(projectID, scope: scope)
        let sketch = store.sketch(for: projectID)
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                if all.isEmpty {
                    emptyNote
                } else {
                    summary(all: all, chosen: chosen)
                    primary(chosen: chosen, sketch: sketch)
                    Divider().overlay(Theme.stroke)
                    secondary(sketch: sketch)
                }
                status
            }
            .padding(24)
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.background)
    }

    // MARK: Sections

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Hand off to your editor")
                .font(.title2.weight(.semibold)).foregroundStyle(Theme.textPrimary)
            Text("Save a file your editing app opens directly: a bin for every scene, clips named "
                 + "like 1B T1, circled takes marked, and each clip's real timecode. No footage is copied.")
                .font(.callout).foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var emptyNote: some View {
        Label("Add clips in Footage first — there's nothing to hand off yet.", systemImage: "tray")
            .foregroundStyle(Theme.textSecondary)
    }

    private func summary(all: [MediaItem], chosen: [MediaItem]) -> some View {
        let ng = all.filter(\.isNG).count
        let circled = all.filter { $0.isCircled == true }.count
        let review = all.filter { !$0.isNG && ($0.effectiveSlateStatus == .needsReview || $0.effectiveSlateStatus == nil) }.count
        return VStack(alignment: .leading, spacing: 10) {
            Picker("Include", selection: $scopeRaw) {
                ForEach(HandOffScope.allCases) { Text($0.rawValue).tag($0.rawValue) }
            }
            .pickerStyle(.radioGroup)

            Text(countLine(chosen: chosen.count, circled: circled, ng: ng))
                .font(.caption.monospacedDigit()).foregroundStyle(Theme.textTertiary)

            if scope == .circled, circled == 0 {
                Text("No takes are circled yet — circle keepers in Log (⌘K), or include everything.")
                    .font(.callout).foregroundStyle(Theme.warning)
            }

            if isFilm, review > 0 {
                HStack(spacing: 8) {
                    Image(systemName: "eye").foregroundStyle(Theme.warning)
                    Text("\(review) clip\(review == 1 ? "" : "s") still need\(review == 1 ? "s" : "") your eye — "
                         + "they'll go in a Needs Review bin.")
                        .font(.callout).foregroundStyle(Theme.textSecondary)
                    Button("Review in Log") { openLog() }.buttonStyle(.link)
                }
            }
        }
    }

    private func countLine(chosen: Int, circled: Int, ng: Int) -> String {
        var parts = ["\(chosen) clip\(chosen == 1 ? "" : "s") in the hand-off"]
        if scope == .keepers, circled > 0 { parts.append("\(circled) circled") }
        if ng > 0 { parts.append("\(ng) NG left out") }
        return parts.joined(separator: " · ")
    }

    private func primary(chosen: [MediaItem], sketch: TimelineSketch) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Editor", selection: $editorRaw) {
                ForEach(EditorFormat.allCases) { Text($0.title).tag($0.rawValue) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 420)

            Toggle("Include the Sketch as a sequence", isOn: $includeSketch)
                .disabled(sketch.isEmpty)
                .help(sketch.isEmpty ? "Your Sketch is empty — block out the cut in the Sketch step first"
                                     : "Adds the Sketch, in order, as a sequence with section markers")

            HStack(spacing: 12) {
                Button { save(chosen: chosen, sketch: sketch) } label: {
                    Label("Save for \(editor == .premiere ? "Premiere / Resolve" : "Final Cut Pro")…",
                          systemImage: "square.and.arrow.down")
                        .padding(.horizontal, 6)
                }
                .buttonStyle(.borderedProminent).tint(Theme.accent).controlSize(.large)
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(store.isExporting || (chosen.isEmpty && (sketch.isEmpty || !includeSketch)))

                Text(howToOpen).font(.caption).foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var howToOpen: String {
        switch editor {
        case .premiere: return "Premiere: File ▸ Import. Resolve: File ▸ Import ▸ Timeline."
        case .finalCut: return "Final Cut Pro: File ▸ Import ▸ XML. Scenes become keyword collections."
        }
    }

    private func secondary(sketch: TimelineSketch) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Other ways").font(.headline).foregroundStyle(Theme.textPrimary)
            otherRow("Copy renamed files…", icon: "square.and.arrow.up.on.square",
                     detail: "Copies every clip into a folder as 1B_T1.mov, RoomTone_Kitchen.mov, … with a SlateLog.csv.") {
                chooseFolder(message: "Choose a folder for renamed copies. Your original files are not changed.") {
                    store.exportRenamedCopies(projectID, to: $0)
                }
            }
            otherRow("Copy the Sketch in order…", icon: "list.number",
                     detail: "Numbered copies (001_1E_T2.mov…) that sort into cut order, plus a shot list.",
                     disabled: sketch.isEmpty) {
                chooseFolder(message: "Choose a folder for the Sketch's clips in order. Originals are not changed.") {
                    store.copySketchInOrder(projectID, to: $0)
                }
            }
            otherRow("Save the Sketch shot list (CSV)…", icon: "tablecells",
                     detail: "Every block in order with scene, take, shot size, location and notes — no copies.",
                     disabled: sketch.isEmpty) {
                saveShotList()
            }
            Label("You can also drag clips from any step straight into your editor's bin.",
                  systemImage: "hand.draw")
                .font(.caption).foregroundStyle(Theme.textTertiary)
        }
    }

    private func otherRow(_ title: String, icon: String, detail: String, disabled: Bool = false,
                          action: @escaping () -> Void) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Button(action: action) { Label(title, systemImage: icon) }
                .buttonStyle(.bordered)
                .disabled(disabled || store.isExporting)
                .frame(minWidth: 230, alignment: .leading)
            Text(detail).font(.caption).foregroundStyle(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var status: some View {
        if store.isExporting {
            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: store.exportProgress).frame(maxWidth: 320)
                Text(store.exportStatusText).font(.caption).foregroundStyle(Theme.textSecondary)
            }
        } else if let result = store.exportResult {
            Label(result, systemImage: result.hasPrefix("Couldn't") || result.hasPrefix("Nothing") || result.hasPrefix("The clips")
                  ? "exclamationmark.triangle" : "checkmark.circle")
                .font(.callout)
                .foregroundStyle(result.hasPrefix("Couldn't") || result.hasPrefix("Nothing") || result.hasPrefix("The clips")
                                 ? Theme.danger : Theme.online)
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
        panel.message = "Save a file for \(editor.title). Your footage stays where it is."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        store.exportForEditor(projectID, format: editor, scope: scope,
                              includeSketch: includeSketch && !sketch.isEmpty, to: url)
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
