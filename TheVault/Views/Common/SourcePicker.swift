//
//  SourcePicker.swift
//  The Vault
//
//  Presents a folder picker for adding source folders, and a small label
//  prompt so the user can name the origin (e.g. "A7IV - SD Card").
//

import AppKit

@MainActor
enum SourcePicker {
    /// Show an open panel allowing one or more folders, then add them as sources.
    static func present(into store: LibraryStore) {
        let panel = NSOpenPanel()
        panel.title = "Add Source Folder"
        panel.prompt = "Add Source"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.message = "Choose folders on any mounted volume — SD card, SSD, internal or external drive."

        if let pid = store.currentProjectID, let name = store.project(pid)?.name {
            panel.message = "Add a card or folder to “\(name)”. Your files stay where they are."
        }
        panel.begin { response in
            guard response == .OK else { return }
            // Into the open project when you're in one; otherwise the library.
            store.addSourcesInContext(panel.urls)
        }
    }

    /// Ask the user to pick a source's folder again, so the sandbox lets the
    /// app read it (first sandboxed launch, or a bookmark that stopped working).
    /// Picking a moved copy re-points the source; clips keep their tags/slates.
    static func relocate(_ source: Source, into store: LibraryStore) {
        let panel = NSOpenPanel()
        panel.title = "Locate “\(source.label)”"
        panel.prompt = "Allow Access"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.message = "Select the folder “\(source.url.lastPathComponent)” so The Vault can read it. "
            + "macOS asks once per folder. Your files stay where they are."
        panel.directoryURL = source.url
        guard panel.runModal() == .OK, let url = panel.url else { return }
        store.relink(source.id, to: url, bookmark: SourceAccess.makeBookmark(for: url))
    }

}
