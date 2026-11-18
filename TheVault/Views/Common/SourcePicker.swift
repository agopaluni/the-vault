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

    private static func suggestedLabel(for url: URL) -> String {
        let folder = url.lastPathComponent
        let type = Source.guessMediaType(for: url)
        return "\(folder) - \(type.defaultLabel)"
    }
}
