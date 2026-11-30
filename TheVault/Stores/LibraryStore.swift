//
//  LibraryStore.swift
//  The Vault
//
//  The single source of truth for app state, observed by the entire UI.
//  Holds the index (sources / items / projects / tags), the active filter and
//  selection, and drives persistence + ingestion. Mutations are debounced to
//  disk so a 10k-item library stays responsive.
//
//  All published state lives on the main actor; heavy work (indexing,
//  thumbnailing, geocoding) is delegated to background services.
//

import Foundation
import SwiftUI
import Combine
import AppKit
import Speech

@MainActor
final class LibraryStore: ObservableObject {

    // MARK: Index
    @Published private(set) var sources: [Source] = [] {
        didSet {
            SourceAccess.shared.sync(sources)
            refreshFiltered()
        }
    }
    @Published private(set) var items: [MediaItem] = [] { didSet { refreshFiltered() } }
    @Published private(set) var projects: [Project] = []
    @Published private(set) var tags: [Tag] = []

    // MARK: UI state
    @Published var filter = MediaFilter() { didSet { refreshFiltered() } }
    @Published var selection: Set<UUID> = [] { didSet { reconcileSelectionOrder() } }

    /// Selection in the order the user picked it — drives drag-out ordering so
    /// clips land on an NLE timeline first-picked → last-picked.
    @Published private(set) var selectionOrder: [UUID] = []
    @Published var detailItemID: UUID?
    @Published var sidebarSelection: SidebarSelection = .allMedia {
        didSet {
            refreshFiltered()
            // Remember the film you were in, so Home can offer "Continue".
            if case .project(let pid) = sidebarSelection {
                UserDefaults.standard.set(pid.uuidString, forKey: "lastProjectID")
            }
        }
    }
    @Published var viewMode: BrowserViewMode = .grid
    /// Sidebar collapsed (drives the split view, the menu label and header insets).
    @Published var sidebarHidden = false

    // MARK: Navigation (projects-first)
    @Published var route: AppRoute = .home

    /// When a project is selected, whether the timeline/map show the curated
    /// selection or every clip from the project's sources.
    @Published var projectScope: ProjectScope = .inProject { didSet { refreshFiltered() } }

    /// Transient message shown when a source can't be added (e.g. duplicate).
    @Published var sourceMessage: String?

    // MARK: Indexing progress
    @Published var isIndexing = false
    @Published var indexingProgress: Double = 0
    @Published var indexingStatusText: String = ""

    // MARK: On-device analysis progress
    @Published var isAnalyzing = false
    @Published var analysisProgress: Double = 0
    @Published var analysisStatusText: String = ""

    // MARK: AI enrichment (Stage B — Claude) progress
    @Published var isEnhancing = false
    @Published var enhancementProgress: Double = 0
    @Published var enhancementStatusText: String = ""
    @Published var enhancementError: String?

    // MARK: Scene / take detection (Film projects)
    @Published var isDetectingSlates = false
    @Published var slateProgress: Double = 0
    @Published var slateStatusText: String = ""
    @Published var slateError: String?
    /// Informational (e.g. speech recognition unavailable → picture only).
    @Published var slateNotice: String?

    // MARK: Renamed-copy export
    @Published var isExporting = false
    @Published var exportProgress: Double = 0
    @Published var exportStatusText: String = ""
    @Published var exportResult: String?

    /// Per-project undo history for the timeline sketch (most recent last).
    // Structure from Script (LibraryStore+Structure)
    @Published var isReadingDialogue = false
    @Published var dialogueProgress: Double = 0
    @Published var dialogueStatusText = ""
    @Published var isRefiningStructure = false
    @Published var structureError: String?
    @Published var structureNotice: String?
    var cancelDialogueReading = false

    @Published private(set) var sketchUndo: [UUID: [TimelineSketch]] = [:]

    /// Mirrored from AppSettings by the UI. Analysis is now user-triggered by
    /// default, so this is off unless the user opts in.
    var autoAnalyzeOnImport = false
    var highPrecisionMotion = false
    var lookUpPlaceNames: Bool {
        get { ingestion.geocodingEnabled }
        set { ingestion.geocodingEnabled = newValue }
    }

    private let store: JSONVaultStore
    private let ingestion: IngestionService
    private let analysisService: AnalysisService
    private let enrichmentService: AIEnrichmentService
    private let slateService: SlateService
    private var saveCancellable: AnyCancellable?
    private let saveSubject = PassthroughSubject<Void, Never>()

    // Fast lookup by id, rebuilt on mutation.
    private var itemIndex: [UUID: Int] = [:]

    init(store: JSONVaultStore = JSONVaultStore()) {
        self.store = store
        self.ingestion = IngestionService()
        self.analysisService = AnalysisService()
        self.enrichmentService = AIEnrichmentService()
        self.slateService = SlateService()
        self.ingestion.delegate = self
        self.analysisService.delegate = self
        self.enrichmentService.delegate = self
        self.slateService.delegate = self

        // Sandbox: keep bookmarks fresh and follow folders that moved.
        SourceAccess.shared.onBookmarkRefreshed = { [weak self] id, data in
            guard let self, let idx = self.sources.firstIndex(where: { $0.id == id }) else { return }
            self.sources[idx].bookmarkData = data
            self.scheduleSave()
        }
        SourceAccess.shared.onResolvedElsewhere = { [weak self] id, url in
            self?.relink(id, to: url, bookmark: nil)
        }

        // Debounce persistence so rapid edits coalesce into one write.
        saveCancellable = saveSubject
            .debounce(for: .seconds(1.0), scheduler: RunLoop.main)
            .sink { [weak self] in self?.persist() }

        loadFromDisk()
    }

    // MARK: - Loading & persistence

    private func loadFromDisk() {
        do {
            let snapshot = try store.load()
            self.sources = snapshot.sources
            self.items = snapshot.items
            self.projects = snapshot.projects
            self.tags = snapshot.tags.isEmpty ? Tag.defaults : snapshot.tags
            // One-time cleanup: clear previously auto-flagged wind noise (it was
            // unreliable) so users don't have to re-analyze to drop false flags.
            for i in items.indices where items[i].analysis?.flags.contains(.windNoise) == true {
                items[i].analysis?.flags.remove(.windNoise)
            }
            rebuildIndex()
            bulkUpdate {
                if snapshot.version < 3 { migrateToExplicitMembership() }
                if snapshot.version < 4 { migrateToSharedSources() }
            }
            refreshSourceAvailability()
            refreshFiltered()
        } catch {
            NSLog("The Vault: failed to load index — \(error.localizedDescription)")
            self.tags = Tag.defaults
        }
    }

    /// v2 → v3: membership used to be derived from source ownership. Bring those
    /// implied members across as explicit ones so existing projects keep their
    /// contents; from here on the user curates additions themselves.
    private func migrateToExplicitMembership() {
        for pIdx in projects.indices {
            let projectID = projects[pIdx].id
            let ownedSourceIDs = Set(sources.filter { $0.projectIDs.contains(projectID) }.map(\.id))
            guard !ownedSourceIDs.isEmpty else { continue }
            let implied = items
                .filter { ownedSourceIDs.contains($0.sourceID) }
                .sorted { ($0.captureDate ?? .distantPast) > ($1.captureDate ?? .distantPast) }
            for item in implied {
                projects[pIdx].add(item.id)
                if let iIdx = itemIndex[item.id] { items[iIdx].projectIDs.insert(projectID) }
            }
        }
        scheduleSave()
    }

    /// v3 → v4: a folder used to be indexed once per scope, so adding the same
    /// folder to both the browser and a project produced two sources and two
    /// copies of every file. Merge duplicate sources by path and fold their
    /// items together, preserving tags, analysis, review state, and membership.
    private func migrateToSharedSources() {
        // 1. Merge sources that point at the same folder.
        var survivorByPath: [String: Int] = [:]      // canonical path -> index
        var sourceRemap: [UUID: UUID] = [:]          // dropped source -> survivor
        var droppedSourceIDs = Set<UUID>()

        for (idx, source) in sources.enumerated() {
            let key = source.canonicalPath
            guard let survivorIdx = survivorByPath[key] else {
                survivorByPath[key] = idx
                continue
            }
            sources[survivorIdx].projectIDs.formUnion(source.projectIDs)
            sources[survivorIdx].isGlobal = sources[survivorIdx].isGlobal || source.isGlobal
            if sources[survivorIdx].bookmarkData == nil {
                sources[survivorIdx].bookmarkData = source.bookmarkData
            }
            sourceRemap[source.id] = sources[survivorIdx].id
            droppedSourceIDs.insert(source.id)
        }
        guard !droppedSourceIDs.isEmpty else { return }

        sources.removeAll { droppedSourceIDs.contains($0.id) }
        for i in items.indices {
            if let survivor = sourceRemap[items[i].sourceID] { items[i].sourceID = survivor }
        }

        // 2. Fold duplicate items (same file, same source) into one.
        var keptByKey: [String: Int] = [:]           // "sourceID|path" -> index
        var itemRemap: [UUID: UUID] = [:]            // dropped item -> kept item
        var droppedItemIDs = Set<UUID>()

        for (idx, item) in items.enumerated() {
            let key = "\(item.sourceID.uuidString)|\(item.url.standardizedFileURL.path)"
            guard let keptIdx = keptByKey[key] else {
                keptByKey[key] = idx
                continue
            }
            items[keptIdx].tagIDs.formUnion(item.tagIDs)
            items[keptIdx].projectIDs.formUnion(item.projectIDs)
            if items[keptIdx].analysis == nil { items[keptIdx].analysis = item.analysis }
            else if items[keptIdx].analysis?.apiModel == nil, item.analysis?.apiModel != nil {
                items[keptIdx].analysis = item.analysis      // prefer AI-enriched
            }
            if items[keptIdx].reviewState == nil { items[keptIdx].reviewState = item.reviewState }
            if let extra = item.userContentTags {
                items[keptIdx].userContentTags = (items[keptIdx].userContentTags ?? []).union(extra)
            }
            if let extra = item.suppressedContentTags {
                items[keptIdx].suppressedContentTags = (items[keptIdx].suppressedContentTags ?? []).union(extra)
            }
            itemRemap[item.id] = items[keptIdx].id
            droppedItemIDs.insert(item.id)
        }

        if !droppedItemIDs.isEmpty {
            items.removeAll { droppedItemIDs.contains($0.id) }
            // 3. Repoint project ordering at surviving items, keeping order.
            for p in projects.indices {
                var seen = Set<UUID>()
                projects[p].orderedItemIDs = projects[p].orderedItemIDs
                    .map { itemRemap[$0] ?? $0 }
                    .filter { seen.insert($0).inserted }
            }
            selection = Set(selection.map { itemRemap[$0] ?? $0 })
        }

        rebuildIndex()
        refreshSourceCounts()
        NSLog("The Vault: merged %d duplicate source(s) and %d duplicate item(s)",
              droppedSourceIDs.count, droppedItemIDs.count)
        scheduleSave()
    }

    private func scheduleSave() { saveSubject.send(()) }

    private func persist() {
        // The old library couldn't be copied into the sandbox: don't save an
        // empty one over the retry (SandboxMigration runs again next launch).
        guard SandboxMigration.problem == nil else { return }
        let snapshot = VaultSnapshot(sources: sources, items: items,
                                     projects: projects, tags: tags)
        DispatchQueue.global(qos: .utility).async { [store] in
            try? store.save(snapshot)
        }
    }

    private func rebuildIndex() {
        itemIndex = Dictionary(uniqueKeysWithValues:
            items.enumerated().map { ($0.element.id, $0.offset) })
    }

    // MARK: - Derived data

    /// Items passing the active filter, sorted. CACHED — recomputing this on
    /// every SwiftUI body evaluation (and once per cell, in the timeline) was
    /// O(n²) per frame and made scrolling jump. Recomputed only when its inputs
    /// change, via `refreshFiltered()`.
    @Published private(set) var filteredItems: [MediaItem] = []

    /// The item IDs currently on screen, in display order. Views publish this so
    /// ⌘A selects exactly what's visible, in the order it's shown (e.g. timeline
    /// order). Not @Published — nothing observes it, avoiding render loops.
    private(set) var visibleItemIDs: [UUID] = []

    func setVisibleItems(_ ids: [UUID]) {
        guard ids != visibleItemIDs else { return }
        visibleItemIDs = ids
    }

    /// Suppresses cache rebuilds during bulk mutations (ingest batches, etc.).
    private var suspendFilterRefresh = false

    func refreshFiltered() {
        guard !suspendFilterRefresh else { return }
        filteredItems = computeFilteredItems()
    }

    /// Run a batch of mutations, rebuilding the filtered cache once at the end.
    private func bulkUpdate(_ body: () -> Void) {
        suspendFilterRefresh = true
        body()
        suspendFilterRefresh = false
        refreshFiltered()
    }

    private func computeFilteredItems() -> [MediaItem] {
        var working = items

        // Sidebar scope first.
        switch sidebarSelection {
        case .allMedia:
            // The browser shows only global-source media; project-owned footage
            // lives inside its project, not here.
            let projectOwned = projectOwnedSourceIDs
            working = working.filter { !projectOwned.contains($0.sourceID) }
        case .source(let id): working = working.filter { $0.sourceID == id }
        case .project(let id):
            switch projectScope {
            case .inProject:
                working = working.filter { isMember($0, ofProject: id) }
            case .sourceMedia:
                let owned = Set(sources(ownedBy: id).map(\.id))
                working = working.filter { owned.contains($0.sourceID) }
            }
        case .untagged:
            let projectOwned = projectOwnedSourceIDs
            working = working.filter { $0.tagIDs.isEmpty && !projectOwned.contains($0.sourceID) }
        case .tag(let id): working = working.filter { $0.tagIDs.contains(id) }
        }

        working = working.filter { filter.matches($0) }
        working.sort { filter.areInOrder($0, $1) }
        return working
    }

    /// Source IDs hidden from the global browser (project-only sources).
    private var projectOwnedSourceIDs: Set<UUID> {
        Set(sources.filter { !$0.isGlobal }.map(\.id))
    }

    /// Membership is explicit — the user curates which pool clips are in the
    /// project (see the project's "Source Media" view).
    func isMember(_ item: MediaItem, ofProject projectID: UUID) -> Bool {
        item.projectIDs.contains(projectID)
    }

    func item(_ id: UUID) -> MediaItem? {
        guard let idx = itemIndex[id], idx < items.count else { return nil }
        return items[idx]
    }

    var selectedItems: [MediaItem] {
        selection.compactMap { item($0) }
    }

    /// Distinct camera labels across the whole library (for the filter UI).
    var availableCameras: [String] {
        Set(items.map(\.cameraLabel)).sorted()
    }

    var availableFormats: [String] {
        Set(items.map(\.fileFormat)).filter { !$0.isEmpty }.sorted()
    }

    func tag(_ id: UUID) -> Tag? { tags.first { $0.id == id } }
    func project(_ id: UUID) -> Project? { projects.first { $0.id == id } }
    func source(_ id: UUID) -> Source? { sources.first { $0.id == id } }

    // MARK: - Sources

    /// Sources shown in the browser.
    var globalSources: [Source] { sources.filter(\.isGlobal) }

    /// Sources attached to a project.
    func sources(ownedBy projectID: UUID) -> [Source] {
        sources.filter { $0.projectIDs.contains(projectID) }
    }

    /// Add a source folder. `ownerProject` nil = a browser source; set = attach
    /// it to that project.
    ///
    /// A folder is only ever indexed ONCE: if a source already covers this
    /// path, it is *attached* to the requested scope and its existing media is
    /// reused, rather than creating a duplicate source and re-indexing every
    /// file. Returns the source (new or existing), or nil if it was already
    /// attached to this exact scope.
    @discardableResult
    func addSource(url: URL, label: String? = nil, ownerProject projectID: UUID? = nil) -> Source? {
        let target = url.standardizedFileURL.path

        if let idx = sources.firstIndex(where: { $0.canonicalPath == target }) {
            let alreadyAttached = projectID.map { sources[idx].projectIDs.contains($0) }
                ?? sources[idx].isGlobal
            if alreadyAttached {
                sourceMessage = "“\(sources[idx].label)” is already added."
                return nil
            }
            // Picked again, so it can be read now: heal a source that lost access.
            if sources[idx].needsAccess || !sources[idx].isAvailable {
                relink(sources[idx].id, to: url, bookmark: SourceAccess.makeBookmark(for: url))
            }
            // Reuse the existing index — attach, don't re-scan.
            if let projectID { sources[idx].projectIDs.insert(projectID) }
            else { sources[idx].isGlobal = true }
            let reused = sources[idx]
            sourceMessage = "“\(reused.label)” was already indexed — reusing its "
                + "\(reused.indexedItemCount) clips instead of scanning again."
            scheduleSave()
            // Pick up anything added to the folder since the last scan.
            if reused.isAvailable { index(source: reused) }
            return reused
        }

        // Capture a security-scoped bookmark so later launches can read it
        // (the open panel / drop only grants access for this launch).
        let bookmark = SourceAccess.makeBookmark(for: url)
        let mediaType = Source.guessMediaType(for: url)
        let resolvedLabel = label ?? defaultLabel(for: url, mediaType: mediaType)
        let source = Source(label: resolvedLabel,
                            path: url.path,
                            bookmarkData: bookmark,
                            mediaType: mediaType,
                            volumeName: Source.volumeName(for: url),
                            projectIDs: projectID.map { [$0] } ?? [],
                            isGlobal: projectID == nil)
        SourceAccess.shared.adopt(source.id, url: url, bookmark: bookmark)
        sources.append(source)
        scheduleSave()
        index(source: source)
        return source
    }

    /// Detach a source from a project. The source (and its index) survives if
    /// the browser or another project still uses it.
    func detachSource(_ sourceID: UUID, fromProject projectID: UUID) {
        guard let idx = sources.firstIndex(where: { $0.id == sourceID }) else { return }
        sources[idx].projectIDs.remove(projectID)
        let orphaned = sources[idx].isOrphaned
        // Drop this project's membership for that source's clips.
        let clipIDs = Set(items.filter { $0.sourceID == sourceID }.map(\.id))
        removeItems(clipIDs, fromProject: projectID)
        if orphaned { removeSource(sourceID) } else { scheduleSave() }
    }

    /// Add a project-owned source (used by the project view's source manager).
    @discardableResult
    func addProjectSource(_ projectID: UUID, url: URL, label: String? = nil) -> Source? {
        addSource(url: url, label: label, ownerProject: projectID)
    }

    private func defaultLabel(for url: URL, mediaType: SourceMediaType) -> String {
        let folder = url.lastPathComponent
        return "\(folder) - \(mediaType.defaultLabel)"
    }

    func renameSource(_ id: UUID, to label: String) {
        guard let idx = sources.firstIndex(where: { $0.id == id }) else { return }
        sources[idx].label = label
        scheduleSave()
    }

    /// Removes a source and all its indexed items (originals are untouched).
    func removeSource(_ id: UUID) {
        recordLibraryUndo("Remove Source")
        sources.removeAll { $0.id == id }      // didSet closes its security scope
        let removed = items.filter { $0.sourceID == id }.map(\.id)
        items.removeAll { $0.sourceID == id }
        // Clean references from projects.
        for i in projects.indices {
            projects[i].orderedItemIDs.removeAll { removed.contains($0) }
        }
        rebuildIndex()
        selection.subtract(removed)
        scheduleSave()
    }

    func reindexSource(_ id: UUID) {
        guard let source = source(id) else { return }
        // Drop existing items for this source, then re-walk.
        items.removeAll { $0.sourceID == id }
        rebuildIndex()
        index(source: source)
    }

    /// Re-checks which sources are currently mounted/available (hot-plug).
    /// Disconnected sources stay in place (greyed out); their indexed items and
    /// cached thumbnails remain visible. When a source reconnects it is
    /// re-scanned for new files — no re-adding required.
    ///
    /// Under the App Sandbox this is also where each source's security scope
    /// is opened (or re-opened after a card is re-inserted). A folder that's
    /// there but can't be opened is marked `needsAccess`, so the user is asked
    /// to locate it instead of the library silently emptying.
    func refreshSourceAvailability() {
        var reconnected: [Source] = []
        var updated = sources
        for i in updated.indices {
            let state = SourceAccess.shared.refresh(updated[i].id)
            let nowAvailable = state == .granted
            if nowAvailable && !updated[i].isAvailable {
                reconnected.append(updated[i])   // offline → online
            }
            updated[i].isAvailable = nowAvailable
            updated[i].needsAccess = state == .needsPermission
        }
        if updated.map(\.isAvailable) != sources.map(\.isAvailable)
            || updated.map(\.needsAccess) != sources.map(\.needsAccess) {
            sources = updated
        }
        // Pick up any new files added while disconnected (existing items kept).
        for source in reconnected { index(source: source) }
        // Let thumbnails that failed while unreadable try again.
        if !reconnected.isEmpty { AccessEpoch.shared.bump() }
    }

    /// How many of a source's clips are in `folder` at the same place inside
    /// it and with the same size — i.e. whether it's really a copy or the moved
    /// original, before the source is pointed at it.
    func relocationMatch(_ id: UUID, in folder: URL) -> (found: Int, total: Int) {
        guard let source = source(id) else { return (0, 0) }
        let oldRoot = source.canonicalPath
        let fm = FileManager.default
        var found = 0, total = 0
        for item in items where item.sourceID == id {
            let p = item.url.standardizedFileURL.path
            guard p.hasPrefix(oldRoot + "/") else { continue }
            total += 1
            let candidate = folder.path + p.dropFirst(oldRoot.count)
            let size = (try? fm.attributesOfItem(atPath: candidate)[.size] as? NSNumber)?.int64Value
            if size == item.fileSize { found += 1 }
        }
        return (found, total)
    }

    /// Sources whose folder is present but which macOS won't let the app read
    /// until the user picks it again (e.g. the first sandboxed launch).
    var sourcesNeedingAccess: [Source] { sources.filter(\.needsAccess) }

    /// Point a source at a folder the user picked (or that its bookmark now
    /// resolves to). If the folder moved, every clip's path moves with it, so
    /// tags, slates and project membership survive. Re-scans for new files.
    ///
    /// A clip found at its new path with the same size is the same file, so
    /// its slate reading and analysis move with it instead of being redone.
    func relink(_ id: UUID, to url: URL, bookmark: Data?) {
        guard let idx = sources.firstIndex(where: { $0.id == id }) else { return }
        let oldRoot = sources[idx].canonicalPath
        let newRoot = url.standardizedFileURL.path      // identity check only
        var source = sources[idx]
        if let bookmark {
            source.bookmarkData = bookmark
            SourceAccess.shared.adopt(id, url: url, bookmark: bookmark)
        }
        if oldRoot != newRoot {
            // Keep an automatic label ("CLIP - SD Card") in step with where the
            // folder now lives; a label the user typed stays as it is.
            let oldDefault = defaultLabel(for: source.url, mediaType: source.mediaType)
            let newType = Source.guessMediaType(for: url)
            if source.label == oldDefault { source.label = defaultLabel(for: url, mediaType: newType) }
            source.mediaType = newType
            source.path = url.path
            source.volumeName = Source.volumeName(for: url)
            let fm = FileManager.default
            var moved = items
            for i in moved.indices where moved[i].sourceID == id {
                let p = moved[i].url.standardizedFileURL.path
                guard p == oldRoot || p.hasPrefix(oldRoot + "/") else { continue }
                let oldPrint = moved[i].analysisFingerprint
                // Compare standardized, but store in the same form the folder
                // scan produces (url.path), or a re-scan would see new files.
                moved[i].path = url.path + p.dropFirst(oldRoot.count)
                let size = (try? fm.attributesOfItem(atPath: moved[i].path)[.size] as? NSNumber)?.int64Value
                guard size == moved[i].fileSize else { continue }   // missing or changed: read again
                let newPrint = moved[i].analysisFingerprint
                if moved[i].analysis?.fileFingerprint == oldPrint { moved[i].analysis?.fileFingerprint = newPrint }
                if moved[i].slate?.fileFingerprint == oldPrint { moved[i].slate?.fileFingerprint = newPrint }
            }
            items = moved
        }
        source.needsAccess = false
        source.isAvailable = false            // refresh below flips it on and re-scans
        sources[idx] = source
        scheduleSave()
        refreshSourceAvailability()
    }

    // MARK: - Ingestion

    private func index(source: Source) {
        isIndexing = true
        indexingProgress = 0
        indexingStatusText = "Scanning \(source.label)…"
        // Only skip files already indexed for THIS source (so the same folder
        // can populate a project source even if a global source also has it).
        let existing = Set(items.filter { $0.sourceID == source.id }.map(\.path))
        ingestion.index(source: source, existingPaths: existing)
    }

    private func upsert(_ newItems: [MediaItem]) {
        bulkUpdate { applyUpsert(newItems) }
    }

    private func applyUpsert(_ newItems: [MediaItem]) {
        for item in newItems {
            if let idx = itemIndex[item.id] {
                items[idx] = item
            } else if let idx = items.firstIndex(where: { $0.path == item.path && $0.sourceID == item.sourceID }) {
                // Same file re-indexed for the SAME source (reconnect / re-scan):
                // preserve tags, project membership, AI analysis, review state.
                var merged = item
                merged.tagIDs = items[idx].tagIDs
                merged.projectIDs = items[idx].projectIDs
                merged.analysis = items[idx].analysis
                merged.reviewState = items[idx].reviewState
                merged.userContentTags = items[idx].userContentTags
                merged.suppressedContentTags = items[idx].suppressedContentTags
                merged.slate = items[idx].slate
                merged.slateOverride = items[idx].slateOverride
                merged.shotSize = items[idx].shotSize
                merged.isCircled = items[idx].isCircled
                merged.filmLocation = items[idx].filmLocation
                items[idx] = merged
            } else {
                items.append(item)
            }
        }
        rebuildIndex()
        refreshSourceCounts()
        scheduleSave()
    }

    private func refreshSourceCounts() {
        var counts: [UUID: Int] = [:]
        for item in items { counts[item.sourceID, default: 0] += 1 }
        for i in sources.indices { sources[i].indexedItemCount = counts[sources[i].id] ?? 0 }
    }

    // MARK: - On-device analysis

    /// IDs of currently-available sources (so we don't try to read ejected drives).
    private var availableSourceIDs: Set<UUID> {
        Set(sources.filter(\.isAvailable).map(\.id))
    }

    func items(inSource sourceID: UUID) -> [MediaItem] {
        items.filter { $0.sourceID == sourceID }
    }

    /// Items eligible to analyze right now (available source; unanalyzed unless forced).
    func analyzableCount(_ itemIDs: Set<UUID>, force: Bool) -> Int {
        let available = availableSourceIDs
        return itemIDs.compactMap { item($0) }
            .filter { available.contains($0.sourceID) && (force || $0.needsAnalysis) }
            .count
    }

    /// Analyze every item that still needs it (new or re-encoded media).
    func analyzePendingItems() {
        guard !isAnalyzing else { return }
        let available = availableSourceIDs
        let pending = items.filter { $0.needsAnalysis && available.contains($0.sourceID) }
        startAnalysis(pending)
    }

    /// Run the on-device pass over a chosen set. `force` re-analyzes already-done
    /// clips; otherwise only clips that still need it are processed. This is the
    /// user-triggered entry point (Analyze Selected / Source / All).
    func analyze(_ itemIDs: Set<UUID>, force: Bool = false) {
        guard !isAnalyzing else { return }
        let available = availableSourceIDs
        let targets = itemIDs.compactMap { item($0) }
            .filter { available.contains($0.sourceID) && (force || $0.needsAnalysis) }
        startAnalysis(targets)
    }

    private func startAnalysis(_ targets: [MediaItem]) {
        guard !isAnalyzing, !targets.isEmpty else { return }
        isAnalyzing = true
        analysisProgress = 0
        analysisService.analyze(items: targets, highPrecisionMotion: highPrecisionMotion)
    }

    // MARK: - AI enrichment (Stage B — spends Claude credits)

    /// Number of clips in `ids` that would actually be sent to the API (used to
    /// label the "Enhance with AI" button and confirm spend).
    func enrichmentCandidates(_ ids: Set<UUID>) -> [MediaItem] {
        ids.compactMap { item($0) }.filter { candidate in
            !candidate.isDiscarded &&
            !candidate.qualityFlags.contains { $0.isMistake } &&   // don't pay to tag mistakes
            (candidate.analysis?.apiModel == nil ||
             candidate.analysis?.fileFingerprint != candidate.analysisFingerprint)
        }
    }

    /// Run Claude content tagging over the eligible members of `ids`.
    func enhanceItems(_ ids: Set<UUID>, ai: AIConfig) {
        guard !isEnhancing else { return }
        let targets = enrichmentCandidates(ids)
        guard !targets.isEmpty else { return }
        enhancementError = nil
        isEnhancing = true
        enhancementProgress = 0
        enrichmentService.enrich(items: targets, ai: ai)
    }

    // MARK: - Scene / take (Film projects)

    /// Video clips in `ids` that would be read (available source; undetected
    /// unless forced).
    func slateDetectableItems(_ ids: Set<UUID>, force: Bool) -> [MediaItem] {
        let available = availableSourceIDs
        return ids.compactMap { item($0) }.filter {
            $0.kind == .video && available.contains($0.sourceID) && (force || $0.needsSlateDetection)
        }
    }

    /// Free, on-device slate reading. Asks for speech-recognition permission
    /// first; without it, slates are read from the picture only.
    func detectSlates(_ ids: Set<UUID>, force: Bool = false) {
        guard !isDetectingSlates else { return }
        let targets = orderedForProcessing(slateDetectableItems(ids, force: force))
        guard !targets.isEmpty else { return }
        isDetectingSlates = true
        slateProgress = 0
        slateError = nil
        slateNotice = nil
        slateStatusText = "Preparing to read slates…"
        // Whisper (on this Mac) hears callouts best. The first read fetches its
        // model in the background; until then macOS's recognizer is used.
        if WhisperModelManager.shared.ensureDownloaded() {
            slateService.detect(items: targets)
            return
        }
        SFSpeechRecognizer.requestAuthorization { status in
            Task { @MainActor in
                if status != .authorized {
                    self.slateNotice = "Speech recognition is off, so slates are read from the picture only. "
                        + "The Whisper speech model is downloading; read again once it's done (Settings ▸ Analysis)."
                } else if !SlateDetector.onDeviceSpeechReady {
                    self.slateNotice = "On-device speech recognition isn't available on this Mac, so slates are "
                        + "read from the picture only until the Whisper model finishes downloading (Settings ▸ Analysis)."
                } else {
                    self.slateNotice = "Downloading the Whisper speech model (once). This read uses macOS speech; "
                        + "Update Readings later for Whisper's sharper hearing."
                }
                self.slateService.detect(items: targets)
            }
        }
    }

    /// Clips worth sending to Claude: read on-device but not settled, never
    /// AI-checked, not overridden by the user, and not mistake footage.
    func slateAICandidates(_ ids: Set<UUID>) -> [MediaItem] {
        let available = availableSourceIDs
        return ids.compactMap { item($0) }.filter { item in
            guard item.kind == .video, available.contains(item.sourceID),
                  item.slateOverride == nil, !item.isDiscarded,
                  !item.qualityFlags.contains(where: { $0.isMistake }),
                  let slate = item.slate,
                  slate.fileFingerprint == item.analysisFingerprint else { return false }
            return !slate.apiChecked && slate.status != .detected && slate.status != .roomTone
        }
    }

    /// Claude fallback for unclear / no-slate clips (spends credits).
    func readSlatesWithAI(_ ids: Set<UUID>, ai: AIConfig) {
        guard !isDetectingSlates else { return }
        let targets = slateAICandidates(ids)
        guard !targets.isEmpty else { return }
        isDetectingSlates = true
        slateProgress = 0
        slateError = nil
        slateStatusText = "Reading slates with AI…"
        slateService.readWithAI(items: targets, ai: ai)
    }

    /// The user's decision always wins; `nil` clears it back to the detection.
    func setSlateOverride(_ override: SlateOverride?, for itemIDs: Set<UUID>) {
        recordUndo(override == nil ? "Clear Manual Setting" : "Set Scene/Take", items: itemIDs)
        for id in itemIDs {
            guard let idx = itemIndex[id] else { continue }
            items[idx].slateOverride = override
        }
        // A confirmed clip is a known neighbour — re-check the clips around it.
        applySceneRuns()
        scheduleSave()
    }

    /// Shoot-level check (SceneRuns): flag scene readings that don't fit how
    /// the shoot names scenes, and match them to the confirmed takes shot
    /// around them. Never touches user choices; re-runs from each clip's
    /// original reading, so it can be applied any number of times.
    func applySceneRuns() {
        var clips: [SceneRuns.Clip] = []
        var base: [UUID: SlateInfo] = [:]
        for item in items where item.kind == .video && (item.slate != nil || item.slateOverride != nil) {
            var trusted = false
            var scene: String?
            var take: Int?
            switch item.slateOverride {
            case .sceneTake(let st)?: trusted = true; scene = st.scene; take = st.take
            case .insert(let ins)?: trusted = true; scene = ins.scene
            case .some: continue                      // room tone / no slate: not part of a run
            case nil:
                guard var s = item.slate else { continue }
                if let pre = s.preRun {                // restore the original reading
                    s.status = pre.status; s.sceneTake = pre.sceneTake
                    s.reviewNote = pre.reviewNote; s.confidence = pre.confidence; s.preRun = nil
                }
                base[item.id] = s
                guard s.status == .detected || s.status == .needsReview else { continue }
                scene = s.sceneTake?.scene; take = s.sceneTake?.take
                trusted = s.status == .detected && s.confidence >= 0.9
                    && s.evidence.isSuperset(of: [.slateImage, .audioCallout])
            }
            clips.append(SceneRuns.Clip(id: item.id, date: item.captureDate,
                                        group: (item.path as NSString).deletingLastPathComponent,
                                        scene: scene, take: take, trusted: trusted))
        }
        let verdicts = SceneRuns.check(clips)

        bulkUpdate {
            for (id, original) in base {
                guard let idx = itemIndex[id] else { continue }
                var s = original
                if let verdict = verdicts[id], verdict != .fine {
                    s.preRun = SlateInfo.PreRun(status: original.status, sceneTake: original.sceneTake,
                                                reviewNote: original.reviewNote, confidence: original.confidence)
                    switch verdict {
                    case .suggest(let sug):
                        s.sceneTake = SceneTake(scene: sug.scene, take: sug.take)
                        s.status = sug.autoAccept ? .detected : .needsReview
                        s.confidence = sug.autoAccept ? 0.75 : 0.4
                        s.reviewNote = sug.note
                    case .suspect(let note):
                        s.status = .needsReview
                        s.confidence = min(original.confidence, 0.4)
                        s.reviewNote = note
                    case .fine: break
                    }
                }
                if items[idx].slate != s { items[idx].slate = s }
            }
        }
    }

    /// Order clips for slate processing by capture date so results stream in
    /// shooting order.
    private func orderedForProcessing(_ list: [MediaItem]) -> [MediaItem] {
        list.sorted { ($0.captureDate ?? .distantPast) < ($1.captureDate ?? .distantPast) }
    }

    /// Scene/take order: slated clips by scene → take, then room tone by
    /// location, then clips needing review, no-slate clips, and unread ones —
    /// each by capture date.
    /// This is the project order, so drag-out to an NLE follows it too.
    func sortedBySceneTake(_ list: [MediaItem]) -> [MediaItem] {
        func bucket(_ i: MediaItem) -> Int {
            switch i.effectiveSlateStatus {
            case .detected?, .insert?: return 0
            case .roomTone?: return 1
            case .needsReview?: return 2
            case .noSlate?: return 3
            case nil: return 4
            }
        }
        return list.sorted { a, b in
            let ba = bucket(a), bb = bucket(b)
            if ba != bb { return ba < bb }
            if let sa = a.effectiveScene, let sb = b.effectiveScene, sa != sb {
                return SceneTake(scene: sa, take: nil) < SceneTake(scene: sb, take: nil)
            }
            // Within a scene: takes in order, then its inserts by name.
            if a.isInsert != b.isInsert { return !a.isInsert }
            if let ta = a.effectiveSceneTake?.take, let tb = b.effectiveSceneTake?.take, ta != tb { return ta < tb }
            if let na = a.insert?.name, let nb = b.insert?.name, na != nb {
                return na.localizedStandardCompare(nb) == .orderedAscending
            }
            let la = a.roomTone?.location ?? "", lb = b.roomTone?.location ?? ""
            if la != lb { return la.localizedStandardCompare(lb) == .orderedAscending }
            return (a.captureDate ?? .distantPast) < (b.captureDate ?? .distantPast)
        }
    }

    func sortProjectBySceneTake(_ projectID: UUID) {
        reorderProject(projectID, to: sortedBySceneTake(items(inProject: projectID)).map(\.id))
    }

    /// Copy the project's clips into `folder` named by scene/take ("1B_T1.mov"),
    /// plus a SlateLog.csv. Originals are only read — never moved or renamed —
    /// and nothing in `folder` is ever overwritten.
    func exportRenamedCopies(_ projectID: UUID, to folder: URL) {
        guard !isExporting else { return }
        let ordered = items(inProject: projectID).filter { $0.isReadable }
        guard !ordered.isEmpty else {
            exportResult = "Nothing to export — the project's files aren't reachable (is the drive connected?)."
            return
        }
        let jobs = ordered.map { ExportJob(item: $0, stem: Self.exportStem(for: $0)) }
        isExporting = true
        exportProgress = 0
        exportResult = nil
        exportStatusText = "Exporting renamed copies…"
        Task.detached(priority: .userInitiated) { [weak self] in
            let summary = Self.performExport(jobs, to: folder) { done, total in
                Task { @MainActor in
                    guard self?.throttled("export", Double(done) / Double(total)) == true else { return }
                    self?.exportProgress = Double(done) / Double(total)
                    self?.exportStatusText = "Copying \(done)/\(total)…"
                }
            }
            await MainActor.run {
                self?.isExporting = false
                self?.exportStatusText = ""
                self?.exportResult = summary
            }
        }
    }

    // MARK: - Progress throttling

    private static var progressStamps: [String: CFAbsoluteTime] = [:]

    /// Every progress tick redraws every view observing the store, and indexing
    /// reports per file. Cap each kind at ~10 updates a second; the final 100%
    /// always goes through so bars finish exactly.
    func throttled(_ key: String, _ fraction: Double) -> Bool {
        let now = CFAbsoluteTimeGetCurrent()
        if fraction < 1, let last = Self.progressStamps[key], now - last < 0.1 { return false }
        Self.progressStamps[key] = now
        return true
    }

    // MARK: - Undo (the window's undo manager, set by ContentView)

    /// Library edits register with the window's undo manager so Edit ▸ Undo /
    /// ⌘Z (and Redo) work everywhere, not just in the Sketch.
    weak var undoManager: UndoManager?

    /// Snapshot exactly what an edit is about to change. Several edits from one
    /// action (e.g. the edit sheet's Save) fall in one run-loop turn, so the
    /// undo manager groups them into a single ⌘Z.
    func recordUndo(_ name: String, items ids: Set<UUID> = [], projects pids: Set<UUID> = []) {
        touchProjects(containing: ids)
        guard let um = undoManager else { return }
        let savedItems = ids.compactMap { item($0) }
        let savedProjects = projects.filter { pids.contains($0.id) }
        guard !savedItems.isEmpty || !savedProjects.isEmpty else { return }
        registerRestore(name, items: savedItems, projects: savedProjects, on: um)
    }

    /// Logging a clip counts as working on its projects ("Edited 2 min ago").
    private func touchProjects(containing ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        let pids = ids.reduce(into: Set<UUID>()) { acc, id in acc.formUnion(item(id)?.projectIDs ?? []) }
        let now = Date()
        for i in projects.indices where pids.contains(projects[i].id) { projects[i].updatedAt = now }
    }

    private func registerRestore(_ name: String, items saved: [MediaItem], projects savedProjects: [Project],
                                 on um: UndoManager) {
        um.registerUndo(withTarget: self) { store in
            // Capture the current state first so the restore can be redone.
            let nowItems = saved.compactMap { store.item($0.id) }
            let nowProjects = store.projects.filter { p in savedProjects.contains { $0.id == p.id } }
            store.registerRestore(name, items: nowItems, projects: nowProjects, on: um)
            store.restore(items: saved, projects: savedProjects)
        }
        um.setActionName(name)
    }

    /// Snapshot everything (sources, clips, projects, tags) — for edits that
    /// remove sources or projects wholesale.
    func recordLibraryUndo(_ name: String) {
        guard let um = undoManager else { return }
        registerLibraryRestore(name, sources: sources, items: items, projects: projects, tags: tags, on: um)
    }

    private func registerLibraryRestore(_ name: String, sources s: [Source], items i: [MediaItem],
                                        projects p: [Project], tags t: [Tag], on um: UndoManager) {
        um.registerUndo(withTarget: self) { store in
            store.registerLibraryRestore(name, sources: store.sources, items: store.items,
                                         projects: store.projects, tags: store.tags, on: um)
            store.bulkUpdate {
                store.sources = s; store.items = i; store.projects = p; store.tags = t
                store.rebuildIndex()
            }
            store.refreshSourceCounts()
            store.scheduleSave()
        }
        um.setActionName(name)
    }

    private func restore(items saved: [MediaItem], projects savedProjects: [Project]) {
        bulkUpdate {
            for it in saved { if let i = itemIndex[it.id] { items[i] = it } }
            for p in savedProjects { if let i = projects.firstIndex(where: { $0.id == p.id }) { projects[i] = p } }
        }
        applySceneRuns()
        scheduleSave()
    }

    // MARK: - Timeline sketch (storage + undo; editing ops in LibraryStore+Sketch)

    func sketch(for projectID: UUID) -> TimelineSketch { project(projectID)?.sketch ?? TimelineSketch() }

    /// The single way a sketch changes, so every edit is undoable.
    func mutateSketch(_ projectID: UUID, _ body: (inout TimelineSketch) -> Void) {
        guard let idx = projects.firstIndex(where: { $0.id == projectID }) else { return }
        let before = projects[idx].sketch ?? TimelineSketch()
        var after = before
        body(&after)
        guard after != before else { return }
        var history = sketchUndo[projectID] ?? []
        history.append(before)
        if history.count > 100 { history.removeFirst(history.count - 100) }
        sketchUndo[projectID] = history
        projects[idx].sketch = after
        projects[idx].updatedAt = Date()
        scheduleSave()
    }

    func undoSketch(_ projectID: UUID) {
        guard let idx = projects.firstIndex(where: { $0.id == projectID }),
              let previous = sketchUndo[projectID]?.popLast() else { return }
        projects[idx].sketch = previous
        scheduleSave()
    }

    /// Edit one project (undoable when `undo` names the action).
    func updateProject(_ id: UUID, undo: String? = nil, _ body: (inout Project) -> Void) {
        guard let idx = projects.firstIndex(where: { $0.id == id }) else { return }
        if let undo { recordUndo(undo, projects: [id]) }
        body(&projects[idx])
        projects[idx].updatedAt = Date()
        scheduleSave()
    }

    /// Edit several clips in one pass (callers record their own undo).
    func setItems(_ itemIDs: Set<UUID>, _ body: (inout MediaItem) -> Void) {
        bulkUpdate {
            for id in itemIDs { if let idx = itemIndex[id] { body(&items[idx]) } }
        }
        scheduleSave()
    }

    func setCircled(_ circled: Bool, for itemIDs: Set<UUID>) {
        recordUndo(circled ? "Circle Take" : "Uncircle Take", items: itemIDs)
        for id in itemIDs {
            guard let idx = itemIndex[id] else { continue }
            items[idx].isCircled = circled ? true : nil
        }
        scheduleSave()
    }

    /// Copy the sketch's clips into `folder` numbered in sketch order
    /// (001_1E_T2.mov, 002_1B_T3.mov…) so they sort into place in any editor,
    /// plus SketchShotList.csv with the full order (repeats included). Each
    /// clip is copied once even if it appears several times.
    func copySketchInOrder(_ projectID: UUID, to folder: URL) {
        guard !isExporting else { return }
        var seen = Set<UUID>()
        let unique = sketch(for: projectID).clipOrder.filter { seen.insert($0).inserted }
            .compactMap { item($0) }
            .filter { $0.isReadable }
        guard !unique.isEmpty else {
            exportResult = "Nothing to copy — the sketch is empty or its files aren't reachable."
            return
        }
        let width = max(3, String(unique.count).count)
        var names: [UUID: String] = [:]
        let jobs = unique.enumerated().map { i, item -> ExportJob in
            let stem = String(format: "%0\(width)d_", i + 1) + Self.exportStem(for: item)
            names[item.id] = stem + (item.url.pathExtension.isEmpty ? "" : ".\(item.url.pathExtension)")
            return ExportJob(item: item, stem: stem)
        }
        let csv = sketchShotListCSV(projectID, copiedNames: names)
        isExporting = true
        exportProgress = 0
        exportResult = nil
        exportStatusText = "Copying sketch in order…"
        Task.detached(priority: .userInitiated) { [weak self] in
            let summary = Self.performExport(jobs, to: folder, extraFiles: [("SketchShotList.csv", csv)]) { done, total in
                Task { @MainActor in
                    guard self?.throttled("export", Double(done) / Double(total)) == true else { return }
                    self?.exportProgress = Double(done) / Double(total)
                    self?.exportStatusText = "Copying \(done)/\(total)…"
                }
            }
            await MainActor.run {
                self?.isExporting = false
                self?.exportStatusText = ""
                self?.exportResult = summary
            }
        }
    }

    // MARK: - Shot sizes

    func shotSizes(for projectID: UUID) -> [String] { project(projectID)?.shotSizes ?? ShotSize.defaults }

    /// Adds a custom shot size to the project's list (keeps the defaults).
    @discardableResult
    func addShotSize(_ name: String, to projectID: UUID) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let idx = projects.firstIndex(where: { $0.id == projectID }) else { return nil }
        var list = projects[idx].shotSizes ?? ShotSize.defaults
        if let existing = list.first(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) { return existing }
        list.append(trimmed)
        projects[idx].shotSizes = list
        scheduleSave()
        return trimmed
    }

    func setShotSize(_ size: String?, for itemIDs: Set<UUID>) {
        recordUndo("Set Shot Size", items: itemIDs)
        let value = size?.trimmingCharacters(in: .whitespacesAndNewlines)
        for id in itemIDs {
            guard let idx = itemIndex[id] else { continue }
            items[idx].shotSize = (value?.isEmpty ?? true) ? nil : value
        }
        scheduleSave()
    }

    /// Scenes used in a project (from takes and inserts), in scene order.
    func scenes(in projectID: UUID) -> [String] {
        let all = Set(items(inProject: projectID).compactMap(\.effectiveScene))
        return all.sorted { SceneTake(scene: $0, take: nil) < SceneTake(scene: $1, take: nil) }
    }

    // MARK: - Locations (Film projects: where room tone was recorded)

    func locations(for projectID: UUID) -> [String] { project(projectID)?.locations ?? [] }

    @discardableResult
    func addLocation(_ name: String, to projectID: UUID) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let idx = projects.firstIndex(where: { $0.id == projectID }) else { return nil }
        var list = projects[idx].locations ?? []
        if let existing = list.first(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) { return existing }
        list.append(trimmed)
        projects[idx].locations = list
        projects[idx].updatedAt = Date()
        scheduleSave()
        return trimmed
    }

    /// Renames the location and every room-tone clip in the project placed there.
    func renameLocation(_ old: String, to new: String, in projectID: UUID) {
        recordUndo("Rename Location", items: Set(items(inProject: projectID).map(\.id)), projects: [projectID])
        let trimmed = new.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != old,
              let idx = projects.firstIndex(where: { $0.id == projectID }),
              let li = projects[idx].locations?.firstIndex(of: old) else { return }
        projects[idx].locations?[li] = trimmed
        projects[idx].updatedAt = Date()
        for item in items(inProject: projectID) {
            guard let i = itemIndex[item.id] else { continue }
            if var info = item.roomTone, info.location == old {
                info.location = trimmed
                items[i].slateOverride = .roomTone(info)
            }
            if item.filmLocation == old { items[i].filmLocation = trimmed }
        }
        scheduleSave()
    }

    /// Clips in the project filed under `location` (shots and room tone).
    func clipCount(at location: String, in projectID: UUID) -> Int {
        items(inProject: projectID).filter { $0.effectiveLocation == location }.count
    }

    /// File clips under a project location (nil clears it). A new name is
    /// added to the project's list; room tone moves with its clip.
    func setFilmLocation(_ location: String?, for itemIDs: Set<UUID>, in projectID: UUID) {
        recordUndo("Set Location", items: itemIDs, projects: [projectID])
        var name: String?
        if let location, !location.trimmingCharacters(in: .whitespaces).isEmpty {
            guard let added = addLocation(location, to: projectID) else { return }
            name = added
        }
        for id in itemIDs {
            guard let idx = itemIndex[id] else { continue }
            items[idx].filmLocation = name
            if var info = items[idx].roomTone, let name {
                info.location = name
                items[idx].slateOverride = .roomTone(info)
            }
        }
        scheduleSave()
    }

    /// Only unused locations can be removed, so no clip loses its placement.
    func removeLocation(_ name: String, from projectID: UUID) {
        guard clipCount(at: name, in: projectID) == 0,
              let idx = projects.firstIndex(where: { $0.id == projectID }) else { return }
        projects[idx].locations?.removeAll { $0 == name }
        scheduleSave()
    }

    // MARK: - Privacy

    /// Clips holding speech transcribed on this Mac (slate callouts, dialogue).
    var transcriptCount: Int {
        items.filter { $0.slate?.transcript != nil || $0.footageReading != nil }.count
    }

    /// Forget every stored transcript. Slate readings keep their result; the
    /// Sketch's script matching listens again the next time it's needed.
    func clearSavedTranscripts() {
        bulkUpdate {
            for i in items.indices where items[i].slate?.transcript != nil || items[i].footageReading != nil {
                items[i].slate?.transcript = nil
                items[i].footageReading = nil
            }
        }
        scheduleSave()
    }

    // MARK: - Review state (non-destructive; never deletes files)

    func setReviewState(_ state: ReviewState, for itemIDs: Set<UUID>) {
        recordUndo(state == .discarded ? "Discard" : state == .approved ? "Approve" : "Mark Unreviewed", items: itemIDs)
        for id in itemIDs where itemIndex[id] != nil {
            items[itemIndex[id]!].reviewState = state
        }
        scheduleSave()
    }

    func setContentTag(_ tag: ContentTag, on itemID: UUID, present: Bool) {
        recordUndo(present ? "Add Content Tag" : "Remove Content Tag", items: [itemID])
        guard let idx = itemIndex[itemID] else { return }
        var added = items[idx].userContentTags ?? []
        var suppressed = items[idx].suppressedContentTags ?? []
        if present { added.insert(tag); suppressed.remove(tag) }
        else { suppressed.insert(tag); added.remove(tag) }
        items[idx].userContentTags = added.isEmpty ? nil : added
        items[idx].suppressedContentTags = suppressed.isEmpty ? nil : suppressed
        scheduleSave()
    }

    // MARK: - Tags

    func createTag(name: String, colorHex: String, projectID: UUID? = nil) -> Tag {
        let tag = Tag(name: name, colorHex: colorHex, projectID: projectID)
        tags.append(tag)
        scheduleSave()
        return tag
    }

    func deleteTag(_ id: UUID) {
        tags.removeAll { $0.id == id }
        for i in items.indices { items[i].tagIDs.remove(id) }
        if filter.tagIDs.contains(id) { filter.tagIDs.remove(id) }
        scheduleSave()
    }

    /// Apply a tag to every item in `itemIDs` (batch tagging).
    func applyTag(_ tagID: UUID, to itemIDs: Set<UUID>) {
        recordUndo("Apply Tag", items: itemIDs)
        for id in itemIDs {
            if let idx = itemIndex[id] { items[idx].tagIDs.insert(tagID) }
        }
        scheduleSave()
    }

    func toggleTag(_ tagID: UUID, on itemID: UUID) {
        recordUndo("Toggle Tag", items: [itemID])
        guard let idx = itemIndex[itemID] else { return }
        if items[idx].tagIDs.contains(tagID) { items[idx].tagIDs.remove(tagID) }
        else { items[idx].tagIDs.insert(tagID) }
        scheduleSave()
    }

    // MARK: - Projects

    @discardableResult
    func createProject(name: String, type: ProjectType) -> Project {
        let project = Project(name: name, type: type)
        projects.append(project)
        scheduleSave()
        return project
    }

    /// Film / Vlog / … can change at any time; Film turns on Scenes & Takes.
    func setProjectType(_ id: UUID, to type: ProjectType) {
        guard let idx = projects.firstIndex(where: { $0.id == id }), projects[idx].type != type else { return }
        recordUndo("Change Project Type", projects: [id])
        projects[idx].type = type
        projects[idx].updatedAt = Date()
        scheduleSave()
    }

    /// The project last opened (for Home's "Continue").
    var lastProject: Project? {
        guard let raw = UserDefaults.standard.string(forKey: "lastProjectID"),
              let id = UUID(uuidString: raw) else { return projects.max { $0.updatedAt < $1.updatedAt } }
        return project(id) ?? projects.max { $0.updatedAt < $1.updatedAt }
    }

    /// The project step to reopen on (raw value of ProjectView.Step).
    func lastStep(for projectID: UUID) -> String? {
        UserDefaults.standard.string(forKey: "projectStep.\(projectID.uuidString)")
    }

    func setLastStep(_ step: String, for projectID: UUID) {
        UserDefaults.standard.set(step, forKey: "projectStep.\(projectID.uuidString)")
    }

    /// The project on screen, if any.
    var currentProjectID: UUID? {
        if route == .browser, case .project(let pid) = sidebarSelection { return pid }
        return nil
    }

    /// Add folders where the user is: into the open project, else the library.
    /// (⌘O and every Add Source button go through here.)
    func addSourcesInContext(_ urls: [URL]) {
        for url in urls {
            if let pid = currentProjectID { addProjectSource(pid, url: url) }
            else { addSource(url: url) }
        }
    }

    // MARK: Reading footage (one action: quality check + slates for films)

    /// Clips in `ids` that still need reading — each clip counted once, whether
    /// it needs the quality check, its slate read, or both.
    func unreadItems(_ ids: Set<UUID>, film: Bool) -> [MediaItem] {
        let available = availableSourceIDs
        return ids.compactMap { item($0) }.filter {
            // Never-read slates only: clips read by an older version of the slate
            // reader are offered as "Update Slate Readings" in the Log instead.
            available.contains($0.sourceID) && ($0.needsAnalysis || (film && $0.kind == .video && $0.slate == nil && $0.slateOverride == nil))
        }
    }

    /// The single "Read Footage" action: on-device quality check, plus slates
    /// in a film. Free; nothing leaves the Mac.
    func readFootage(_ ids: Set<UUID>, film: Bool) {
        analyze(ids, force: false)
        // Only the clips never read — the button's count is exactly what runs.
        if film { detectSlates(Set(ids.compactMap { item($0) }.filter { $0.slate == nil && $0.slateOverride == nil }.map(\.id))) }
    }

    var isReadingFootage: Bool { isAnalyzing || isDetectingSlates }

    /// Clips that have had the quality check (so "no flags" means checked, not unknown).
    func checkedCount(_ ids: Set<UUID>) -> Int {
        ids.compactMap { item($0) }.filter { !$0.needsAnalysis }.count
    }

    /// Bring clips into a film and read them right away (on-device, free).
    func addToFilm(_ ids: Set<UUID>, projectID: UUID) {
        addItems(ids, toProject: projectID)
        if project(projectID)?.type == .film { readFootage(ids, film: true) }
        else { analyze(ids, force: false) }
    }

    func deleteProject(_ id: UUID) {
        // Deleting can remove the project's own source folders and every clip's
        // logging with them — snapshot the whole library so ⌘Z brings it all back.
        recordLibraryUndo("Delete Project")
        bulkUpdate {
            // Detach this project from its sources. A source is only removed if
            // nothing else uses it — a folder shared with the browser or another
            // project keeps its index. Originals on disk are never touched.
            for i in sources.indices { sources[i].projectIDs.remove(id) }
            let orphanedSourceIDs = Set(sources.filter(\.isOrphaned).map(\.id))
            sources.removeAll { orphanedSourceIDs.contains($0.id) }
            let removedItems = items.filter { orphanedSourceIDs.contains($0.sourceID) }.map(\.id)
            items.removeAll { orphanedSourceIDs.contains($0.sourceID) }
            selection.subtract(removedItems)

            projects.removeAll { $0.id == id }
            for i in items.indices { items[i].projectIDs.remove(id) }
            rebuildIndex()
            if case .project(let pid) = sidebarSelection, pid == id { sidebarSelection = .allMedia }
            scheduleSave()
        }
    }

    func renameProject(_ id: UUID, to name: String) {
        recordUndo("Rename Project", projects: [id])
        guard let idx = projects.firstIndex(where: { $0.id == id }) else { return }
        projects[idx].name = name
        projects[idx].updatedAt = Date()
        scheduleSave()
    }

    /// Add items to a project (and back-reference on each item).
    func addItems(_ itemIDs: Set<UUID>, toProject projectID: UUID) {
        recordUndo("Add to Project", items: itemIDs, projects: [projectID])
        guard let pIdx = projects.firstIndex(where: { $0.id == projectID }) else { return }
        for id in itemIDs {
            projects[pIdx].add(id)
            if let iIdx = itemIndex[id] { items[iIdx].projectIDs.insert(projectID) }
        }
        scheduleSave()
    }

    /// Remove every clip from a project, leaving its sources (and the pool)
    /// intact so the user can curate from scratch. Files are untouched.
    func clearProjectMembers(_ projectID: UUID) {
        recordUndo("Clear Project Selection", items: Set(project(projectID)?.orderedItemIDs ?? []), projects: [projectID])
        guard let pIdx = projects.firstIndex(where: { $0.id == projectID }) else { return }
        let ids = projects[pIdx].orderedItemIDs
        projects[pIdx].orderedItemIDs.removeAll()
        projects[pIdx].updatedAt = Date()
        for id in ids {
            if let iIdx = itemIndex[id] { items[iIdx].projectIDs.remove(projectID) }
        }
        scheduleSave()
    }

    func removeItems(_ itemIDs: Set<UUID>, fromProject projectID: UUID) {
        recordUndo("Remove from Project", items: itemIDs, projects: [projectID])
        guard let pIdx = projects.firstIndex(where: { $0.id == projectID }) else { return }
        for id in itemIDs {
            projects[pIdx].remove(id)
            if let iIdx = itemIndex[id] { items[iIdx].projectIDs.remove(projectID) }
        }
        scheduleSave()
    }

    /// Persist a new ordering for a project's members (drag to reorder).
    func reorderProject(_ projectID: UUID, to orderedIDs: [UUID]) {
        recordUndo("Reorder", projects: [projectID])
        guard let pIdx = projects.firstIndex(where: { $0.id == projectID }) else { return }
        projects[pIdx].orderedItemIDs = orderedIDs
        projects[pIdx].updatedAt = Date()
        scheduleSave()
    }

    /// Members of a project — the curated selection, in saved order. Media from
    /// the project's sources is NOT automatically a member; the user picks from
    /// the pool (see `poolItems(forProject:)`) and adds explicitly.
    func items(inProject projectID: UUID) -> [MediaItem] {
        (project(projectID)?.orderedItemIDs ?? []).compactMap { item($0) }
    }

    /// Everything available to a project: all media from the sources it owns.
    /// This is the pool the user browses to add footage.
    func poolItems(forProject projectID: UUID) -> [MediaItem] {
        let ownedSourceIDs = Set(sources(ownedBy: projectID).map(\.id))
        guard !ownedSourceIDs.isEmpty else { return [] }
        return items
            .filter { ownedSourceIDs.contains($0.sourceID) }
            .sorted { ($0.captureDate ?? .distantPast) > ($1.captureDate ?? .distantPast) }
    }

    // MARK: - Selection helpers

    /// ⌘A — select everything currently on screen, in the order it's displayed
    /// (so a timeline selection drags out in timeline order).
    func selectAll() {
        selectAll(ids: visibleItemIDs.isEmpty ? filteredItems.map(\.id) : visibleItemIDs)
    }

    /// Select a specific ordered list, preserving that order for drag-out.
    func selectAll(ids: [UUID]) {
        selection = Set(ids)
        selectionOrder = ids
    }

    func clearSelection() { selection.removeAll(); selectionAnchor = nil }

    /// Keep `selectionOrder` in sync with any mutation of `selection`.
    private func reconcileSelectionOrder() {
        let current = selection
        selectionOrder.removeAll { !current.contains($0) }
        let known = Set(selectionOrder)
        for id in current where !known.contains(id) { selectionOrder.append(id) }
    }

    /// URLs to drag when a drag starts on `id`: the whole ordered selection if
    /// that clip is part of it, otherwise just that clip.
    func dragURLs(startingFrom id: UUID) -> [URL] {
        let urls: [URL]
        if selection.contains(id), !selectionOrder.isEmpty {
            urls = fileURLs(for: selectionOrder)
        } else {
            urls = fileURLs(for: [id])
        }
        // The same file can be indexed under two sources (e.g. a folder added
        // both to the browser and to a project) — don't hand the same path over
        // twice, order preserved.
        var seen = Set<String>()
        return urls.filter { seen.insert($0.standardizedFileURL.path).inserted }
    }

    /// Anchor for shift-range selection (last plainly-clicked item).
    @Published var selectionAnchor: UUID?

    /// Unified click selection honoring ⌘ (toggle) and ⇧ (extend range).
    /// `ordered` is the currently-displayed item order, needed for ranges.
    func handleSelect(_ id: UUID, in ordered: [UUID],
                      modifiers: NSEvent.ModifierFlags = NSEvent.modifierFlags,
                      openDetail: Bool = true) {
        let mods = modifiers
        if mods.contains(.command) {
            if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
            selectionAnchor = id
        } else if mods.contains(.shift),
                  let anchor = selectionAnchor ?? selectionOrder.last,
                  let a = ordered.firstIndex(of: anchor),
                  let b = ordered.firstIndex(of: id) {
            let range = a <= b ? a...b : b...a
            // Insert one at a time so selectionOrder follows display order.
            for rid in ordered[range] where !selection.contains(rid) { selection.insert(rid) }
            // anchor stays put so the range can be re-dragged
        } else {
            selection = [id]
            selectionAnchor = id
            if openDetail { detailItemID = id }
        }
    }

    /// URLs for the currently selected items (used by clipboard / Finder / drag).
    var selectedURLs: [URL] { fileURLs(for: selectedItems.map(\.id)) }

    /// The original files for these clips, in order, with their sources open
    /// for reading — a sandboxed app can only hand another app (an NLE, Finder)
    /// a file it can read itself, so this is the way out for drags and copies.
    func fileURLs(for ids: [UUID]) -> [URL] {
        let clips = ids.compactMap { item($0) }
        SourceAccess.shared.ensureAccess(toAll: clips.map(\.sourceID))
        return clips.map(\.url)
    }
}

// MARK: - IngestionServiceDelegate

extension LibraryStore: IngestionServiceDelegate {
    nonisolated func ingestion(_ service: IngestionService, didIndex batch: [MediaItem]) {
        Task { @MainActor in self.upsert(batch) }
    }

    nonisolated func ingestion(_ service: IngestionService,
                               didProgress fraction: Double, status: String) {
        Task { @MainActor in
            guard self.throttled("index", fraction) else { return }
            self.indexingProgress = fraction
            self.indexingStatusText = status
        }
    }

    nonisolated func ingestionDidFinish(_ service: IngestionService) {
        Task { @MainActor in
            self.isIndexing = false
            self.indexingStatusText = ""
            self.refreshSourceCounts()
            self.scheduleSave()
            if self.autoAnalyzeOnImport { self.analyzePendingItems() }
        }
    }

    nonisolated func ingestion(_ service: IngestionService,
                               didGeocode itemID: UUID, name: String) {
        Task { @MainActor in
            if let idx = self.itemIndex[itemID] {
                self.items[idx].locationName = name
                self.scheduleSave()
            }
        }
    }

    nonisolated func ingestion(_ service: IngestionService, didReport message: String) {
        Task { @MainActor in self.sourceMessage = message }
    }
}

// MARK: - AnalysisServiceDelegate

extension LibraryStore: AnalysisServiceDelegate {
    nonisolated func analysis(_ service: AnalysisService,
                              didAnalyze itemID: UUID, result: MediaAnalysis) {
        Task { @MainActor in
            if let idx = self.itemIndex[itemID] {
                self.items[idx].analysis = result
                self.scheduleSave()
            }
        }
    }

    nonisolated func analysis(_ service: AnalysisService,
                              didProgress fraction: Double, status: String) {
        Task { @MainActor in
            guard self.throttled("analysis", fraction) else { return }
            self.analysisProgress = fraction
            self.analysisStatusText = status
        }
    }

    nonisolated func analysisDidFinish(_ service: AnalysisService) {
        Task { @MainActor in
            self.isAnalyzing = false
            self.analysisStatusText = ""
        }
    }
}

// MARK: - AIEnrichmentDelegate

extension LibraryStore: AIEnrichmentDelegate {
    nonisolated func enrichment(_ service: AIEnrichmentService, didEnrich itemID: UUID,
                                tags: Set<ContentTag>, scene: String?, model: String) {
        Task { @MainActor in
            guard let idx = self.itemIndex[itemID] else { return }
            // Merge API tags into the existing (on-device) analysis, preserving
            // flags and scores. The result is a hybrid suggestion.
            var analysis = self.items[idx].analysis
                ?? MediaAnalysis(fileFingerprint: self.items[idx].analysisFingerprint)
            analysis.contentTags.formUnion(tags)
            analysis.source = analysis.flags.isEmpty && analysis.scores == nil ? .api : .hybrid
            analysis.apiModel = model
            analysis.sceneDescription = scene
            analysis.analyzedAt = Date()
            self.items[idx].analysis = analysis
            self.scheduleSave()
        }
    }

    nonisolated func enrichment(_ service: AIEnrichmentService,
                                didProgress fraction: Double, status: String) {
        Task { @MainActor in
            guard self.throttled("enhance", fraction) else { return }
            self.enhancementProgress = fraction
            self.enhancementStatusText = status
        }
    }

    nonisolated func enrichment(_ service: AIEnrichmentService, didFail message: String) {
        Task { @MainActor in self.enhancementError = message }
    }

    nonisolated func enrichmentDidFinish(_ service: AIEnrichmentService) {
        Task { @MainActor in
            self.isEnhancing = false
            self.enhancementStatusText = ""
        }
    }
}

// MARK: - Renamed-copy export

private struct ExportJob: Sendable {
    let source: URL
    let stem: String
    let originalName: String
    let scene: String
    let take: String
    let status: String
    let evidence: String
    let confidence: String
    let camera: String
    let captured: String
    let location: String
    let note: String
    let shotSize: String
    let insertName: String

    init(item: MediaItem, stem: String) {
        source = item.url
        self.stem = stem
        originalName = item.filename
        let st = item.effectiveSceneTake
        scene = item.effectiveScene ?? ""
        take = st?.take.map(String.init) ?? ""
        if item.isRoomTone { status = "roomTone" }
        else if item.isInsert { status = "insert" }
        else if item.slateOverride != nil { status = "manual" }
        else { status = item.slate?.status.rawValue ?? "not read" }
        evidence = item.slate?.evidence.map(\.rawValue).sorted().joined(separator: "+") ?? ""
        confidence = item.slateOverride != nil ? "1.00"
            : item.slate.map { String(format: "%.2f", $0.confidence) } ?? ""
        camera = item.cameraLabel
        location = item.effectiveLocation ?? ""
        note = item.roomTone?.note ?? ""
        shotSize = item.shotSize ?? ""
        insertName = item.insert?.name ?? ""
        captured = item.captureDate.map { ISO8601DateFormatter().string(from: $0) } ?? ""
    }
}

extension LibraryStore {
    /// Export filename stem (no extension) for a clip.
    nonisolated static func exportStem(for item: MediaItem) -> String {
        let original = (item.filename as NSString).deletingPathExtension
        let size = item.shotSize.map { "_" + safeComponent($0) } ?? ""
        if let st = item.effectiveSceneTake { return st.fileStem + size }
        if let ins = item.insert {
            let name = safeComponent(ins.name)
            return "\(ins.scene)_INS" + (name.isEmpty ? "" : "_\(name)") + size
        }
        switch item.effectiveSlateStatus {
        case .roomTone?:
            let loc = item.roomTone.map { safeComponent($0.location) } ?? ""
            return loc.isEmpty ? "RoomTone_\(original)" : "RoomTone_\(loc)"
        case .noSlate?:
            if let d = item.shotDescription { return "NoSlate_\(safeComponent(d))_\(original)" }
            return "NoSlate_\(original)"
        case .needsReview?:
            return "Review_\(original)"
        default:
            return original
        }
    }

    /// Filesystem-safe: letters, digits, '-' and '_'; spaces → '-'; ≤ 40 chars.
    nonisolated static func safeComponent(_ s: String) -> String {
        let mapped = s.map { ch -> Character in
            if ch.isLetter || ch.isNumber || ch == "-" || ch == "_" { return ch }
            return ch.isWhitespace ? "-" : "\u{0}"
        }.filter { $0 != "\u{0}" }
        var out = String(mapped)
        while out.contains("--") { out = out.replacingOccurrences(of: "--", with: "-") }
        out = out.trimmingCharacters(in: CharacterSet(charactersIn: "-_"))
        return String(out.prefix(40))
    }

    /// Copies on a background thread. Never overwrites: collisions (e.g. A and
    /// B camera both slated 1B T1) become 1B_T1_2.mov, 1B_T1_3.mov…
    nonisolated fileprivate static func performExport(_ jobs: [ExportJob], to folder: URL,
                                                      extraFiles: [(name: String, text: String)] = [],
                                                      progress: (Int, Int) -> Void) -> String {
        let fm = FileManager.default
        var used = Set<String>()
        var rows = ["original_file,new_file,scene,take,status,shot_size,insert_name,evidence,confidence,camera,captured,location,room_tone_note"]
        var copied = 0
        var failed: [String] = []

        for (i, job) in jobs.enumerated() {
            let ext = job.source.pathExtension
            var name = ext.isEmpty ? job.stem : "\(job.stem).\(ext)"
            var n = 2
            while used.contains(name.lowercased()) || fm.fileExists(atPath: folder.appendingPathComponent(name).path) {
                name = ext.isEmpty ? "\(job.stem)_\(n)" : "\(job.stem)_\(n).\(ext)"
                n += 1
            }
            used.insert(name.lowercased())
            do {
                try fm.copyItem(at: job.source, to: folder.appendingPathComponent(name))
                copied += 1
                rows.append([job.originalName, name, job.scene, job.take, job.status,
                             job.shotSize, job.insertName, job.evidence, job.confidence, job.camera, job.captured,
                             job.location, job.note]
                    .map(csvField).joined(separator: ","))
            } catch {
                failed.append(job.originalName)
            }
            progress(i + 1, jobs.count)
        }

        var logName = "SlateLog.csv"
        var n = 2
        while fm.fileExists(atPath: folder.appendingPathComponent(logName).path) {
            logName = "SlateLog_\(n).csv"; n += 1
        }
        try? (rows.joined(separator: "\n") + "\n")
            .write(to: folder.appendingPathComponent(logName), atomically: true, encoding: .utf8)
        var extraNames: [String] = []
        for extra in extraFiles {
            let base = (extra.name as NSString).deletingPathExtension
            let ext = (extra.name as NSString).pathExtension
            var name = extra.name
            var k = 2
            while fm.fileExists(atPath: folder.appendingPathComponent(name).path) { name = "\(base)_\(k).\(ext)"; k += 1 }
            try? extra.text.write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8)
            extraNames.append(name)
        }

        let logs = ([logName] + extraNames).joined(separator: " and ")
        var summary = "Copied \(copied) clip\(copied == 1 ? "" : "s") to \(folder.lastPathComponent) with \(logs)."
        if !failed.isEmpty { summary += " \(failed.count) failed: \(failed.prefix(3).joined(separator: ", "))" }
        return summary
    }

    nonisolated static func csvField(_ s: String) -> String {
        // Names, notes and cues can come from imported scripts or from Claude.
        // A field starting with = + - @ (or a tab/CR) is a formula in Excel and
        // Numbers, so it's prefixed with ' and stays plain text (OWASP CSV
        // injection). Scene codes and runtimes never start with these.
        var s = s
        if let first = s.first, "=+-@\t\r".contains(first) { s = "'" + s }
        guard s.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) else { return s }
        return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}

// MARK: - SlateServiceDelegate

extension LibraryStore: SlateServiceDelegate {
    nonisolated func slates(_ service: SlateService, didDetect itemID: UUID, result: SlateInfo) {
        Task { @MainActor in
            guard let idx = self.itemIndex[itemID] else { return }
            var info = result
            if let old = self.items[idx].slate, old.fileFingerprint == result.fileFingerprint {
                // Re-read of the same file. If Claude already settled it and the
                // new on-device pass is less sure, keep Claude's answer (don't make
                // the user pay for it twice) — just mark it as re-read.
                let calloutDisagrees: Bool = {
                    guard let a = result.audioReading, a.isComplete, let aScene = a.scene,
                          let st = old.sceneTake else { return false }
                    return SlateCombiner.mergeScenes(visual: st.scene, audio: aScene).conflict || st.take != a.take
                }()
                if old.apiChecked, old.status == .detected, result.status != .detected, !calloutDisagrees {
                    var kept = old
                    kept.detectorVersion = result.detectorVersion
                    kept.transcript = result.transcript ?? old.transcript
                    kept.clapTime = result.clapTime
                    self.items[idx].slate = kept
                    self.scheduleSave()
                    return
                }
                if info.shotDescription == nil { info.shotDescription = old.shotDescription }
            }
            self.items[idx].slate = info
            self.scheduleSave()
        }
    }

    nonisolated func slates(_ service: SlateService, didReadWithAI itemID: UUID,
                            result r: AISlateResult, model: String) {
        Task { @MainActor in
            guard let idx = self.itemIndex[itemID] else { return }
            let item = self.items[idx]
            var info = item.slate ?? SlateInfo(status: .noSlate, fileFingerprint: item.analysisFingerprint)
            // Claude's answer becomes the new baseline for the shoot-level check.
            if let pre = info.preRun {
                info.status = pre.status; info.sceneTake = pre.sceneTake
                info.reviewNote = pre.reviewNote; info.confidence = pre.confidence; info.preRun = nil
            }
            info.apiChecked = true
            if let d = r.shotDescription { info.shotDescription = d }

            if r.hasSlate, let scene = r.scene, let audio = info.audioReading, audio.isComplete,
               let aScene = audio.scene,
               SlateCombiner.mergeScenes(visual: scene, audio: aScene).conflict || (r.take != nil && r.take != audio.take) {
                // A complete spoken callout outranks Claude's read of a blurry
                // board: keep the callout, and note what Claude saw.
                info.evidence.insert(.ai)
                info.sceneTake = SceneTake(scene: aScene, take: audio.take)
                info.status = .detected
                info.reviewNote = "AI read \(SlateReading(scene: scene, take: r.take).label) — kept the callout"
                info.confidence = 0.8
            } else if r.hasSlate, let scene = r.scene {
                info.sceneTake = SceneTake(scene: scene, take: r.take)
                info.evidence.insert(.ai)
                info.confidence = r.confidence
                if r.take != nil, r.confidence >= 0.5 {
                    info.status = .detected
                    info.reviewNote = nil
                } else {
                    info.status = .needsReview
                    info.reviewNote = r.take == nil ? "AI read the scene but not the take"
                                                    : "AI reading is low-confidence"
                }
            } else if r.hasSlate {
                info.status = .needsReview
                info.reviewNote = "Slate visible, but AI couldn't read it either"
            } else if info.visualReading == nil && info.audioReading == nil {
                info.status = .noSlate
                info.reviewNote = nil
            }
            self.items[idx].slate = info
            self.scheduleSave()
        }
    }

    nonisolated func slates(_ service: SlateService, didProgress fraction: Double, status: String) {
        Task { @MainActor in
            guard self.throttled("slates", fraction) else { return }
            self.slateProgress = fraction
            self.slateStatusText = status
        }
    }

    nonisolated func slates(_ service: SlateService, didFail message: String) {
        Task { @MainActor in self.slateError = message }
    }

    nonisolated func slatesDidFinish(_ service: SlateService) {
        Task { @MainActor in
            self.applySceneRuns()
            self.scheduleSave()
            self.isDetectingSlates = false
            self.slateStatusText = ""
        }
    }
}
