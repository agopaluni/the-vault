//
//  NewProjectSheet.swift
//  The Vault
//
//  Create a project and attach one or more source folders (camera cards,
//  drives). Each source can be given a nickname; duplicates are rejected. The
//  project opens on its Footage step, where you pick which clips belong.
//  Film is the default type — it turns on scenes & takes.
//

import SwiftUI
import AppKit

struct NewProjectSheet: View {
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss

    struct PendingSource: Identifiable {
        let id = UUID()
        let url: URL
        var nickname: String
    }

    @State private var name = ""
    @State private var type: ProjectType = .film
    @State private var pending: [PendingSource] = []
    @State private var inlineMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("New Project")
                .font(.title3.bold())
                .foregroundStyle(Theme.textPrimary)

            nameAndType
            sourcesSection

            if let inlineMessage {
                Label(inlineMessage, systemImage: "exclamationmark.circle")
                    .font(.caption).foregroundStyle(Theme.warning)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Create") { create() }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 480)
        .background(Theme.surface)
    }

    // MARK: Sections

    private var nameAndType: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Name").font(.caption).foregroundStyle(Theme.textSecondary)
                    TextField(type == .film ? "Film title" : "e.g. Tokyo Trip", text: $name)
                        .textFieldStyle(.roundedBorder)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Type").font(.caption).foregroundStyle(Theme.textSecondary)
                    Picker("Type", selection: $type) {
                        ForEach(ProjectType.allCases, id: \.self) { t in
                            Label(t.displayName, systemImage: t.symbolName).tag(t)
                        }
                    }
                    .labelsHidden().frame(width: 150)
                }
            }
            Text(typeExplanation)
                .font(.caption).foregroundStyle(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var typeExplanation: String {
        type == .film
            ? "Film reads each clip's slate and spoken callout into scenes and takes (1B T1), and adds circled takes, the Sketch and hand-off to your editor."
            : "Flags shaky, blurry and accidental clips and groups them by content. You can switch a project to Film any time."
    }

    private var sourcesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Sources").font(.caption).foregroundStyle(Theme.textSecondary)
                Spacer()
                Button { addSources() } label: { Label("Add Source…", systemImage: "plus") }
                    .controlSize(.small)
            }

            if pending.isEmpty {
                Text("Add the camera card or folders you shot on. You'll pick which clips belong in the project next — you can also add sources later.")
                    .font(.caption).foregroundStyle(Theme.textTertiary)
            } else {
                VStack(spacing: 6) {
                    ForEach($pending) { $source in
                        HStack(spacing: 8) {
                            Image(systemName: "folder").foregroundStyle(Theme.textSecondary)
                            VStack(alignment: .leading, spacing: 1) {
                                TextField("Nickname", text: $source.nickname)
                                    .textFieldStyle(.roundedBorder)
                                Text(source.url.path).font(.caption2)
                                    .foregroundStyle(Theme.textTertiary).lineLimit(1)
                            }
                            Button {
                                pending.removeAll { $0.id == source.id }
                            } label: { Image(systemName: "xmark.circle.fill") }
                                .buttonStyle(.plain).foregroundStyle(Theme.textTertiary)
                                .help("Remove this source")
                                .accessibilityLabel("Remove \(source.url.lastPathComponent)")
                        }
                        .padding(8)
                        .cardBackground(Theme.surfaceRaised)
                    }
                }
            }
        }
    }

    // MARK: Logic

    private func addSources() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        guard panel.runModal() == .OK else { return }

        for url in panel.urls {
            let path = url.standardizedFileURL.path
            if pending.contains(where: { $0.url.standardizedFileURL.path == path }) {
                inlineMessage = "“\(url.lastPathComponent)” is already in this list."
                continue
            }
            let type = Source.guessMediaType(for: url)
            pending.append(PendingSource(url: url,
                                         nickname: "\(url.lastPathComponent) - \(type.defaultLabel)"))
            inlineMessage = nil
        }
    }

    private func create() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let project = store.createProject(name: trimmed.isEmpty ? "Untitled Project" : trimmed, type: type)
        for source in pending {
            store.addSource(url: source.url,
                            label: source.nickname.trimmingCharacters(in: .whitespaces),
                            ownerProject: project.id)
        }
        store.setLastStep("footage", for: project.id)
        store.sidebarSelection = .project(project.id)
        store.viewMode = .grid
        store.route = .browser
        dismiss()
    }
}
