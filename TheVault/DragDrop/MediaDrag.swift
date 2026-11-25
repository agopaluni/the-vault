//
//  MediaDrag.swift
//  The Vault
//
//  Drag-out support so selected media can be dropped into Finder, FCP,
//  Lightroom, Premiere, or any other app. `itemProvider(for:)` vends the REAL
//  on-disk file URL via NSItemProvider for SwiftUI `.onDrag`: receiving apps
//  get a reference to the original (no copy, original untouched). Multi-file
//  drags in order are handled by MediaDragSource.
//

import AppKit
import UniformTypeIdentifiers

enum MediaDrag {

    /// NSItemProvider that exposes the file's real URL to the drag session.
    static func itemProvider(for item: MediaItem) -> NSItemProvider {
        let provider = NSItemProvider()
        // Sandbox: another app can only receive a file this app can read.
        let url = SourceAccess.shared.withAccess(to: item) { item.url }
        let typeID = (UTType(filenameExtension: url.pathExtension)
                      ?? .data).identifier

        provider.registerFileRepresentation(forTypeIdentifier: typeID,
                                             fileOptions: [],
                                             visibility: .all) { completion in
            // Hand back the ORIGINAL url; `false` => system must not move it.
            completion(url, false, nil)
            return nil
        }
        provider.suggestedName = item.filename
        return provider
    }
}
