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
    ///
    /// Also used for a disconnected drive whose footage was copied elsewhere
    /// (e.g. off the card into Downloads): the chosen folder is checked for the
    /// same files before the source moves, and tags, slates, take names and
    /// analysis carry over without reading the footage again.
    static func relocate(_ source: Source, into store: LibraryStore) {
        let panel = NSOpenPanel()
        panel.title = "Locate “\(source.label)”"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        if source.needsAccess {
            panel.prompt = "Allow Access"
            panel.message = "Select the folder “\(source.url.lastPathComponent)” so The Vault can read it. "
                + "macOS asks once per folder. Your files stay where they are."
            panel.directoryURL = source.url
        } else {
            panel.prompt = "Use This Folder"
            panel.message = "Choose the folder that now holds the clips from “\(source.label)” "
                + "(for example a copy on your Mac). Take names, tags and slates carry over."
            if SourceAccess.volumeIsMounted(forPath: source.path) { panel.directoryURL = source.url }
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let match = store.relocationMatch(source.id, in: url)
        if match.total > 0 && match.found < match.total {
            let alert = NSAlert()
            if match.found == 0 {
                alert.alertStyle = .warning
                alert.messageText = "None of the clips from “\(source.label)” are in “\(url.lastPathComponent)”."
                alert.informativeText = "Choose the folder that holds them, with the same files and subfolders."
                alert.addButton(withTitle: "OK")
                alert.runModal()
                return
            }
            alert.messageText = "Found \(match.found) of \(match.total) clips in “\(url.lastPathComponent)”."
            alert.informativeText = "The other \(match.total - match.found) will show as missing. "
                + "Clips that were found keep their take names, tags and readings."
            alert.addButton(withTitle: "Use This Folder")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        store.relink(source.id, to: url, bookmark: SourceAccess.makeBookmark(for: url))
    }

}
