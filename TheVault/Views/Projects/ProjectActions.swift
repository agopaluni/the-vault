//
//  ProjectActions.swift
//  The Vault
//
//  Rename / Change Type / Delete for a project — the same menu and the same
//  sheet + confirmation wherever a project appears (sidebar, project header,
//  Projects list), so deleting is never one stray click.
//

import SwiftUI

enum ProjectAction: Identifiable {
    case rename(UUID)
    case delete(UUID)

    var id: String {
        switch self {
        case .rename(let id): return "rename-\(id)"
        case .delete(let id): return "delete-\(id)"
        }
    }
    var projectID: UUID {
        switch self { case .rename(let id), .delete(let id): return id }
    }
}

/// Menu items for a project (use inside a Menu or .contextMenu).
struct ProjectMenuItems: View {
    @EnvironmentObject private var store: LibraryStore
    let project: Project
    @Binding var pending: ProjectAction?

    var body: some View {
        Button("Rename…") { pending = .rename(project.id) }
        Menu("Project Type") {
            ForEach(ProjectType.allCases, id: \.self) { type in
                Button {
                    store.setProjectType(project.id, to: type)
                } label: {
                    if project.type == type { Label(type.displayName, systemImage: "checkmark") }
                    else { Text(type.displayName) }
                }
            }
        }
        Divider()
        Button("Delete Project…", role: .destructive) { pending = .delete(project.id) }
    }
}

private struct ProjectActionsModifier: ViewModifier {
    @EnvironmentObject private var store: LibraryStore
    @Binding var pending: ProjectAction?

    private var renaming: Binding<ProjectAction?> {
        Binding(get: { if case .rename? = pending { return pending } else { return nil } },
                set: { pending = $0 })
    }
    private var deletingProject: Project? {
        if case .delete(let id)? = pending { return store.project(id) }
        return nil
    }

    func body(content: Content) -> some View {
        content
            .sheet(item: renaming) { action in
                if let project = store.project(action.projectID) {
                    RenameProjectSheet(name: project.name) { store.renameProject(project.id, to: $0) }
                }
            }
            .confirmationDialog(deletingProject.map { "Delete “\($0.name)”?" } ?? "Delete Project?",
                                isPresented: Binding(get: { deletingProject != nil },
                                                     set: { if !$0 { pending = nil } }),
                                titleVisibility: .visible) {
                Button("Delete Project", role: .destructive) {
                    if let project = deletingProject {
                        if store.sidebarSelection == .project(project.id) { store.sidebarSelection = .allMedia }
                        store.deleteProject(project.id)
                    }
                    pending = nil
                }
                Button("Cancel", role: .cancel) { pending = nil }
            } message: {
                Text("The project, its scene and take logging, and its Sketch are removed from The Vault. "
                     + "Your footage files are not touched. Edit ▸ Undo brings it all back.")
            }
    }
}

extension View {
    /// Presents the rename sheet / delete confirmation for `pending`.
    func projectActions(_ pending: Binding<ProjectAction?>) -> some View {
        modifier(ProjectActionsModifier(pending: pending))
    }
}

struct RenameProjectSheet: View {
    @State var name: String
    let onSave: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Rename Project").font(.headline)
            TextField("Project name", text: $name)
                .textFieldStyle(.roundedBorder)
                .onSubmit(save)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Rename", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(trimmed.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 360)
    }

    private func save() {
        guard !trimmed.isEmpty else { return }
        onSave(trimmed)
        dismiss()
    }
}
