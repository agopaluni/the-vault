//
//  MediaContextMenu.swift
//  The Vault
//
//  Shared right-click menu for media cells (grid, timeline, project, map):
//  tagging, add-to-project, reveal, copy paths, and project removal.
//

import SwiftUI

struct MediaContextMenu: View {
    @EnvironmentObject private var store: LibraryStore
    let item: MediaItem
    /// Off where the surrounding view has its own Add/Remove (the Footage step).
    var showsMembership = true

    /// Items the action applies to: the current selection if `item` is part of
    /// it, otherwise just `item`.
    private var targetIDs: Set<UUID> {
        store.selection.contains(item.id) ? store.selection : [item.id]
    }

    var body: some View {
        Button("Open Preview") { store.detailItemID = item.id }
        Divider()

        Menu("Add Tag") {
            ForEach(store.tags) { tag in
                Button {
                    store.applyTag(tag.id, to: targetIDs)
                } label: {
                    Label(tag.name, systemImage: "tag")
                }
            }
            if store.tags.isEmpty { Text("No tags yet") }
        }

        if showsMembership {
            if let pid = store.currentProjectID {
                // Inside a project: only what applies to this project.
                if item.projectIDs.contains(pid) {
                    Button("Remove from \(store.project(pid)?.type == .film ? "Film" : "Project")") {
                        store.removeItems(targetIDs, fromProject: pid)
                    }
                }
            } else if !store.projects.isEmpty {
                Menu("Add to Project") {
                    ForEach(store.projects) { project in
                        Button(project.name) {
                            store.addItems(targetIDs, toProject: project.id)
                        }
                        .disabled(targetIDs.allSatisfy { store.item($0)?.projectIDs.contains(project.id) == true })
                    }
                }
            }
        }

        Divider()
        Button("Reveal in Finder") {
            NSWorkspace.shared.reveal(targetIDs.compactMap { store.item($0)?.url })
        }
        Button("Copy File Paths") {
            NSPasteboard.general.writeFileURLs(targetIDs.compactMap { store.item($0)?.url })
        }
    }
}
