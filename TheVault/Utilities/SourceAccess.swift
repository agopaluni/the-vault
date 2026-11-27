//
//  SourceAccess.swift
//  The Vault
//
//  Security-scoped access to source folders under the App Sandbox.
//
//  The sandbox only lets the app read a folder the user picked (open panel or
//  drag) for the rest of that launch. To read it again on a later launch the
//  app resolves the security-scoped bookmark saved with the Source and calls
//  `startAccessingSecurityScopedResource()`. This type owns that for every
//  source: it resolves each bookmark at most once, keeps the scope open while
//  the source is in the library and its drive is mounted (AVPlayer, thumbnails
//  and drag-out all read lazily, long after any one call returns), refreshes
//  stale bookmarks, and stops access exactly once when the source is removed,
//  its drive goes away, or the app quits. Start and stop are therefore
//  balanced per source rather than per read.
//
//  Every read of a clip goes through `withAccess(to:)` / `ensureAccess(to:)`
//  so a source that wasn't opened yet (just added, drive just mounted) is
//  opened before the read rather than failing silently.
//
//  Unsandboxed builds (e.g. a Debug build with the sandbox off) behave as
//  before: a folder is readable when it exists.
//

import Foundation

final class SourceAccess: @unchecked Sendable {
    static let shared = SourceAccess()

    enum State: Equatable {
        /// The folder can be read now.
        case granted
        /// Its drive isn't mounted (or the folder is gone). Plug it in.
        case offline
        /// The folder is there but macOS won't let the app read it until the
        /// user picks it again (no bookmark, or one made before the sandbox).
        case needsPermission
    }

    /// True when running inside the App Sandbox.
    static let isSandboxed = ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil

    /// A stale bookmark was re-created; persist the new data. Called on the main queue.
    var onBookmarkRefreshed: ((UUID, Data) -> Void)?
    /// The bookmark resolved to a different path (folder moved, volume renamed).
    /// Called on the main queue with the new folder URL.
    var onResolvedElsewhere: ((UUID, URL) -> Void)?

    private struct Entry {
        var path: String
        var bookmark: Data?
        /// The resolved URL whose scope is open (sandboxed only).
        var scoped: URL?
        /// Last answer, so repeated failures don't re-resolve on every read.
        var lastState: State?
    }

    private let lock = NSRecursiveLock()
    private var entries: [UUID: Entry] = [:]

    // MARK: Registration

    /// Keep the registry in step with the library's sources. Sources that
    /// disappeared have their scope closed.
    func sync(_ sources: [Source]) {
        lock.lock(); defer { lock.unlock() }
        let live = Set(sources.map(\.id))
        for id in entries.keys where !live.contains(id) { closeLocked(id); entries[id] = nil }
        for source in sources {
            if var e = entries[source.id] {
                if e.bookmark != source.bookmarkData || e.path != source.path {
                    let pathChanged = e.path != source.path
                    e.bookmark = source.bookmarkData
                    e.path = source.path
                    // A new bookmark for an open scope (stale refresh) keeps the
                    // scope; a new path or a bookmark that never opened retries.
                    if pathChanged || e.scoped == nil { e.lastState = nil }
                    entries[source.id] = e
                    if pathChanged { closeLocked(source.id) }
                }
            } else {
                entries[source.id] = Entry(path: source.path, bookmark: source.bookmarkData)
            }
        }
    }

    // MARK: Access

    /// Opens the source's scope if needed and reports whether it's readable.
    /// Cheap once open; safe from any thread.
    @discardableResult
    func ensureAccess(to sourceID: UUID) -> State {
        lock.lock()
        guard var e = entries[sourceID] else { lock.unlock(); return .offline }

        if !Self.isSandboxed {
            lock.unlock()
            return Self.directoryExists(e.path) ? .granted : .offline
        }
        if e.scoped != nil { lock.unlock(); return .granted }
        // Don't hammer bookmark resolution for a source we already know can't open;
        // `refresh` clears this on mount/unmount and when the user re-picks it.
        if let last = e.lastState, last != .granted { lock.unlock(); return last }

        var refreshed: Data?
        var movedTo: URL?
        let state: State
        if let bookmark = e.bookmark,
           let (url, stale) = Self.resolve(bookmark),
           url.startAccessingSecurityScopedResource() {
            if Self.directoryExists(url.path) {
                e.scoped = url
                state = .granted
                if stale {
                    refreshed = try? url.bookmarkData(options: .withSecurityScope,
                                                      includingResourceValuesForKeys: nil,
                                                      relativeTo: nil)
                }
                if url.standardizedFileURL.path != URL(fileURLWithPath: e.path).standardizedFileURL.path {
                    movedTo = url
                }
            } else {
                url.stopAccessingSecurityScopedResource()
                state = .offline
            }
        } else {
            // No bookmark, one made before the sandbox, or one that no longer
            // opens. If the drive is here, the user has to pick the folder again
            // (without access the sandbox can't tell "deleted" from "not allowed",
            // so they can also pick a moved copy). Otherwise it's just unplugged.
            state = Self.volumeIsMounted(forPath: e.path) ? .needsPermission : .offline
        }
        e.lastState = state
        entries[sourceID] = e
        lock.unlock()

        if let refreshed {
            DispatchQueue.main.async { [weak self] in self?.onBookmarkRefreshed?(sourceID, refreshed) }
        }
        if let movedTo {
            DispatchQueue.main.async { [weak self] in self?.onResolvedElsewhere?(sourceID, movedTo) }
        }
        if state != .granted {
            NSLog("The Vault: no access to source \(sourceID) at \(e.path) (\(state))")
        }
        return state
    }

    /// Run `body` with the source readable (if it can be). The scope stays
    /// open afterwards, so lazily-reading consumers (AVPlayer, drags) keep working.
    @discardableResult
    func withAccess<T>(to sourceID: UUID, _ body: () throws -> T) rethrows -> T {
        ensureAccess(to: sourceID)
        return try body()
    }

    @discardableResult
    func withAccess<T>(to item: MediaItem, _ body: () throws -> T) rethrows -> T {
        try withAccess(to: item.sourceID, body)
    }

    /// Opens every source in `ids` (used before handing clips to another app).
    func ensureAccess<S: Sequence>(toAll ids: S) where S.Element == UUID {
        for id in Set(ids) { ensureAccess(to: id) }
    }

    /// Re-check one source after a mount / unmount: drop a scope whose folder
    /// vanished and try again, so a re-inserted card is readable immediately.
    @discardableResult
    func refresh(_ sourceID: UUID) -> State {
        lock.lock()
        if var e = entries[sourceID] {
            if let url = e.scoped, !Self.directoryExists(url.path) {
                url.stopAccessingSecurityScopedResource()
                e.scoped = nil
            }
            if e.scoped == nil { e.lastState = nil }
            entries[sourceID] = e
        }
        lock.unlock()
        return ensureAccess(to: sourceID)
    }

    /// Adopt a URL the user just picked (open panel / drop) for this source:
    /// the process can read it now, and `bookmark` lets later launches do so.
    func adopt(_ sourceID: UUID, url: URL, bookmark: Data?) {
        lock.lock(); defer { lock.unlock() }
        closeLocked(sourceID)
        entries[sourceID] = Entry(path: url.path, bookmark: bookmark)
    }

    func close(_ sourceID: UUID) {
        lock.lock(); defer { lock.unlock() }
        closeLocked(sourceID)
        entries[sourceID]?.lastState = nil
    }

    func closeAll() {
        lock.lock(); defer { lock.unlock() }
        for id in entries.keys { closeLocked(id) }
    }

    private func closeLocked(_ id: UUID) {
        guard let url = entries[id]?.scoped else { return }
        url.stopAccessingSecurityScopedResource()
        entries[id]?.scoped = nil
    }

    // MARK: Helpers

    /// Bookmark for a folder the process can read right now.
    static func makeBookmark(for url: URL) -> Data? {
        try? url.bookmarkData(options: .withSecurityScope,
                              includingResourceValuesForKeys: nil,
                              relativeTo: nil)
    }

    private static func resolve(_ bookmark: Data) -> (URL, Bool)? {
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: bookmark,
                                 options: [.withSecurityScope, .withoutUI, .withoutMounting],
                                 relativeTo: nil,
                                 bookmarkDataIsStale: &stale) else { return nil }
        return (url, stale)
    }

    private static func directoryExists(_ path: String) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
    }

    /// Whether the volume a path lives on is mounted. Paths outside /Volumes
    /// are on the startup disk.
    static func volumeIsMounted(forPath path: String) -> Bool {
        let parts = URL(fileURLWithPath: path).standardizedFileURL.pathComponents
        guard parts.count >= 3, parts[1] == "Volumes" else { return true }
        let root = "/Volumes/" + parts[2]
        let mounted = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil,
                                                            options: []) ?? []
        return mounted.contains { $0.standardizedFileURL.path == root }
    }
}

extension MediaItem {
    /// Opens the item's source for reading (sandbox) and checks the file is
    /// there. Use before any read of the original.
    var isReadable: Bool {
        // Under the sandbox `fileExists` can be true for a file the app isn't
        // allowed to read, so the source's access state decides first.
        SourceAccess.shared.ensureAccess(to: sourceID) == .granted
            && FileManager.default.fileExists(atPath: path)
    }
}

/// Bumped whenever a source becomes readable (drive plugged in, folder
/// located). Thumbnail cells key their load on it, so frames that failed while
/// a source was unreadable load as soon as it can be read. Cells observe only
/// this, not the whole library, so it costs nothing until it changes.
@MainActor
final class AccessEpoch: ObservableObject {
    static let shared = AccessEpoch()
    @Published private(set) var value = 0
    func bump() { value &+= 1 }
}
