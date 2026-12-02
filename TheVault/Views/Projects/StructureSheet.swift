//
//  StructureSheet.swift
//  The Vault
//
//  Structure from Script: add the script (and, if you have one, the shot
//  list), let The Vault listen to one take per setup, review the suggested
//  structure, optionally have Claude refine it, then write it into the Sketch.
//

import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct StructureSheet: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    let projectID: UUID

    @AppStorage("structure.frames") private var sendFrames = true
    @State private var replace = true
    @AppStorage("structure.circledOnly") private var circledOnly = false
    @State private var importError: String?
    @State private var aiSend: AISend?

    private var project: Project? { store.project(projectID) }
    private var plan: StructurePlan? { project?.structurePlan }

    var body: some View {
        let setups = store.filmSetups(projectID)
        let unread = store.setupsNeedingReading(projectID).count
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider().overlay(Theme.stroke)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    inputs
                    footageRow(setups: setups.count, unread: unread)
                    Divider().overlay(Theme.stroke)
                    suggestion(unread: unread)
                }
                .padding(20)
            }
            Divider().overlay(Theme.stroke)
            footer
        }
        .frame(width: 760, height: 640)
        .background(Theme.surface)
        .aiConsent($aiSend)
        .onAppear {
            if plan == nil, !setups.isEmpty { store.suggestStructure(projectID) }
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Structure from Script").font(.title3.weight(.semibold)).foregroundStyle(Theme.textPrimary)
            Text("The Vault listens to one take of each setup, finds the script lines it covers, and suggests "
                 + "an order — scenes in script order, wide shots first, singles interlaced in conversations. "
                 + "It arranges setups (1A, 4B…), not takes: each one uses its circled take, or the latest (unless Circled takes only is on).")
                .font(.callout).foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
    }

    // MARK: Inputs

    private var inputs: some View {
        VStack(alignment: .leading, spacing: 10) {
            inputRow(title: "Script",
                     detail: project?.script.map { s in
                         "\(s.sourceName) — \(s.scenes.count) scene\(s.scenes.count == 1 ? "" : "s"), "
                         + "\(s.dialogueCount) lines of dialogue, \(s.characters.prefix(4).map(\.capitalized).joined(separator: ", "))"
                     },
                     empty: "Final Draft, PDF, Fountain, Word or text",
                     icon: "text.book.closed",
                     prominent: project?.script == nil,
                     add: { pick(script: true) },
                     remove: { store.removeScript(projectID) })
            inputRow(title: "Shot list (optional)",
                     detail: project?.shotList.map { "\($0.sourceName) — \($0.entries.count) shots. A hint only: the footage wins where they differ." },
                     empty: "Excel, CSV, PDF or text. Helps name who's in each shot; never required.",
                     icon: "list.bullet.rectangle",
                     prominent: false,
                     add: { pick(script: false) },
                     remove: { store.removeShotList(projectID) })
            if let importError {
                Label(importError, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(Theme.danger)
            }
        }
    }

    private func inputRow(title: String, detail: String?, empty: String, icon: String, prominent: Bool,
                          add: @escaping () -> Void, remove: @escaping () -> Void) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: icon).foregroundStyle(Theme.textSecondary).frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline).foregroundStyle(Theme.textPrimary)
                Text(detail ?? empty).font(.caption)
                    .foregroundStyle(detail == nil ? Theme.textTertiary : Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if detail != nil {
                Button("Replace…", action: add).controlSize(.small)
                Button("Remove", action: remove).controlSize(.small)
            } else if prominent {
                Button("Add…", action: add).buttonStyle(.borderedProminent).tint(Theme.accent).controlSize(.small)
            } else {
                Button("Add…", action: add).controlSize(.small)
            }
        }
    }

    private func footageRow(setups: Int, unread: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "waveform.and.person.filled").foregroundStyle(Theme.textSecondary).frame(width: 18)
            VStack(alignment: .leading, spacing: 4) {
                Text("What was shot").font(.headline).foregroundStyle(Theme.textPrimary)
                if store.isReadingDialogue {
                    ProgressView(value: store.dialogueProgress).frame(maxWidth: 320)
                    Text(store.dialogueStatusText).font(.caption).foregroundStyle(Theme.textSecondary)
                } else {
                    Text(unread == 0
                         ? "All \(setups) setups listened to on this Mac."
                         : "\(setups - unread) of \(setups) setups listened to. Listening reads one take per setup on this "
                           + "Mac (nothing is uploaded) — roughly \(max(1, unread / 6)) min.")
                        .font(.caption).foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let notice = store.structureNotice {
                    Text(notice).font(.caption).foregroundStyle(Theme.textSecondary)
                }
            }
            Spacer()
            if store.isReadingDialogue {
                Button("Stop") { store.cancelDialogueReading = true }.controlSize(.small)
            } else if unread > 0 {
                Button("Listen to \(unread) Setup\(unread == 1 ? "" : "s")") { store.readSetupDialogue(projectID) }
                    .buttonStyle(.borderedProminent).tint(project?.script == nil ? Theme.surfaceRaised : Theme.accent)
                    .controlSize(.small)
            }
        }
    }

    // MARK: Suggestion

    @ViewBuilder
    private func suggestion(unread: Int) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text("Suggested structure").font(.headline).foregroundStyle(Theme.textPrimary)
            if let plan {
                Text(plan.source == .claude ? "refined by AI" : "free, on this Mac")
                    .font(.caption).foregroundStyle(Theme.textTertiary)
            }
            Spacer()
            Button("Redo (Free)") { store.suggestStructure(projectID) }
                .controlSize(.small)
                .disabled(store.isReadingDialogue || store.isRefiningStructure)
                .help("Rebuild the suggestion with the on-device rules")
            claudeButton(unread: unread)
        }
        if let error = store.structureError {
            Label(error, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(Theme.danger)
        }
        if store.isRefiningStructure {
            HStack(spacing: 8) { ProgressView().controlSize(.small); Text("\(settings.providerName(for: .structure)) is structuring…").font(.callout) }
                .foregroundStyle(Theme.textSecondary)
        }
        if let plan {
            if !plan.summary.isEmpty {
                Text(plan.summary).font(.callout).foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            ForEach(Array(plan.sections.enumerated()), id: \.offset) { _, section in
                sectionPreview(section)
            }
            if !plan.unplaced.isEmpty {
                Text("Not placed: " + plan.unplaced.joined(separator: ", "))
                    .font(.caption).foregroundStyle(Theme.warning)
            }
        } else {
            Text("Add the script and listen to the footage to get a suggestion. Without a script, setups are "
                 + "ordered by scene and letter.")
                .font(.callout).foregroundStyle(Theme.textTertiary)
        }
    }

    private func claudeButton(unread: Int) -> some View {
        let choice = settings.choices[.structure]
        let ai = settings.providerName(for: .structure)
        let cost = choice.flatMap { store.structureEstimate(projectID, model: $0.model, frames: sendFrames) }
        return HStack(spacing: 8) {
            Toggle("Frames", isOn: $sendFrames)
                .toggleStyle(.checkbox).controlSize(.small)
                .help("Also show \(ai) one small frame per setup — better when there's no shot list")
            Button("Refine with \(ai)" + (cost.map { String(format: " (~$%.2f)", max($0, 0.01)) } ?? "")) {
                Task {
                    guard let config = await settings.aiConfig(for: .structure) else { return }
                    AIConsent.request(AISend(to: config,
                        what: "the script text, a transcript of what each setup covers"
                            + (sendFrames ? " and one frame per setup" : "")
                            + " (no audio or video)") {
                        store.refineStructure(projectID, ai: config, frames: sendFrames)
                    }, pending: $aiSend)
                }
            }
            .controlSize(.small)
            .disabled(!settings.isReady(.structure) || store.isRefiningStructure || store.isReadingDialogue || project?.script == nil)
            .help(!settings.isReady(.structure) ? "Add a Claude, GPT or Gemini API key in Settings ▸ AI"
                  : project?.script == nil ? "Add the script first"
                  : "One request to \(choice?.model ?? ai): the script text, what each setup covers"
                    + (sendFrames ? " and one frame per setup" : "") + ". No audio or video is sent.")
        }
    }

    private func sectionPreview(_ section: StructurePlan.Section) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(section.title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.textPrimary)
            FlowLayout(spacing: 4) {
                ForEach(Array(section.blocks.enumerated()), id: \.offset) { _, block in
                    blockChip(block)
                }
            }
            if let note = section.note {
                Text(note).font(.caption).foregroundStyle(Theme.textTertiary)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.surfaceRaised))
    }

    @ViewBuilder
    private func blockChip(_ block: StructurePlan.Block) -> some View {
        switch block {
        case .shot(let shot):
            shotChip(shot)
        case .group(let title, let shots):
            HStack(spacing: 3) {
                Text(title).font(.caption2.weight(.semibold)).foregroundStyle(Theme.textSecondary).padding(.trailing, 2)
                ForEach(Array(shots.enumerated()), id: \.offset) { _, s in shotChip(s) }
            }
            .padding(4)
            .background(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.accent.opacity(0.5)))
        case .card(let text):
            Text(text).font(.caption).foregroundStyle(Theme.textTertiary)
                .padding(.horizontal, 6).padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.stroke, style: StrokeStyle(lineWidth: 1, dash: [3])))
        }
    }

    private func shotChip(_ shot: StructurePlan.Shot) -> some View {
        Text(shortLabel(shot.setup))
            .font(.caption.monospaced().weight(.medium))
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 4).fill(sceneColor(shot.setup).opacity(0.25)))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(sceneColor(shot.setup).opacity(0.6)))
            .foregroundStyle(Theme.textPrimary)
            .help(shot.cue ?? shot.setup)
    }

    private func shortLabel(_ code: String) -> String {
        if code.hasPrefix("NS ") { return "No slate " + code.dropFirst(3) }
        if let r = code.range(of: " INS ") { return code[..<r.lowerBound] + " ins: " + code[r.upperBound...].prefix(18) }
        return code
    }

    private func sceneColor(_ code: String) -> Color {
        let scene = code.split(separator: " ").first.map(String.init) ?? code
        return Color(hex: SceneColor.hex(for: scene)) ?? Theme.accent
    }

    // MARK: Footer

    private var footer: some View {
        HStack {
            if !(store.sketch(for: projectID).isEmpty) {
                Picker("", selection: $replace) {
                    Text("Replace the Sketch").tag(true)
                    Text("Add above the current Sketch").tag(false)
                }
                .labelsHidden().fixedSize()
                .help("Either way, Edit ▸ Undo puts the Sketch back")
            }
            Toggle("Circled takes only", isOn: $circledOnly)
                .help("Leave out setups with no circled take, instead of using their latest take")
            Spacer()
            Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            Button("Apply to Sketch") {
                store.applyStructure(projectID, replace: replace || store.sketch(for: projectID).isEmpty,
                                     circledOnly: circledOnly)
                dismiss()
            }
            // The one amber action is "Add…" until there's a script to structure from.
            .buttonStyle(.borderedProminent).tint(project?.script == nil ? Theme.surfaceRaised : Theme.accent)
            .keyboardShortcut(.defaultAction)
            .disabled(plan == nil || store.isRefiningStructure)
        }
        .padding(16)
    }

    // MARK: Files

    private func pick(script: Bool) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = script ? "Choose the screenplay (Final Draft, PDF, Fountain, Word or text)."
                               : "Choose the shot list (Excel, CSV, PDF, Word or text)."
        let exts = script ? ["fdx", "pdf", "fountain", "txt", "docx", "doc", "rtf"]
                          : ["xlsx", "csv", "tsv", "pdf", "txt", "docx", "doc", "rtf"]
        panel.allowedContentTypes = exts.compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            if script { try store.importScript(url, into: projectID) } else { try store.importShotList(url, into: projectID) }
            importError = nil
            store.suggestStructure(projectID)
        } catch {
            importError = error.localizedDescription
        }
    }
}
