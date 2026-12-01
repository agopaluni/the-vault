//
//  ContentView.swift
//  The Vault
//
//  Sidebar (projects, library) | the page (a project's steps, or the library
//  browser) | an optional detail panel. Each page draws its own header; there
//  is no window toolbar and no status bar.
//

import SwiftUI
import UniformTypeIdentifiers

/// Switches between the projects-first Home screen and the library browser.
struct RootView: View {
    @EnvironmentObject private var store: LibraryStore
    /// Sources the user said "Later" to; a newly blocked one asks again.
    @State private var deferredAccess: Set<UUID> = []
    @State private var migrationAcknowledged = false

    /// Ask about sources that need access, unless the user said "Later" to
    /// every one of them; close the prompt once none are left.
    private func updateAccessPrompt() {
        let pending = Set(store.sourcesNeedingAccess.map(\.id))
        if !pending.isEmpty && !pending.isSubset(of: deferredAccess) {
            SourceAccessPrompt.show(store: store) {
                deferredAccess.formUnion(store.sourcesNeedingAccess.map(\.id))
            }
        } else if pending.isEmpty {
            SourceAccessPrompt.dismiss()
        }
    }

    private func startNewProject() {
        store.route = .home
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .vaultShowNewProject, object: nil)
        }
    }

    var body: some View {
        Group {
            switch store.route {
            case .home: HomeView()
            case .browser: ContentView()
            }
        }
        // Presented after the window is up (a sheet due on the very first
        // frame can be dropped), and again whenever a newly blocked source appears.
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                updateAccessPrompt()
                // First launch: the tour (queues behind the access sheet if both show).
                TutorialPrompt.showIfFirstLaunch(onNewProject: startNewProject)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            updateAccessPrompt()
        }
        .onChange(of: store.sourcesNeedingAccess.map(\.id)) { _ in updateAccessPrompt() }
        .alert("Couldn’t open your library", isPresented: .constant(SandboxMigration.problem != nil && !migrationAcknowledged)) {
            Button("OK") { migrationAcknowledged = true }
        } message: {
            Text(SandboxMigration.problem ?? "")
        }
    }
}

struct ContentView: View {
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.undoManager) private var undoManager
    private var columns: Binding<NavigationSplitViewVisibility> {
        Binding(get: { store.sidebarHidden ? .detailOnly : .all },
                set: { store.sidebarHidden = ($0 == .detailOnly) })
    }
    var body: some View {
        NavigationSplitView(columnVisibility: columns) {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 300)
        } detail: {
            mainArea
        }
        .environment(\.sidebarCollapsed, store.sidebarHidden)
        .background(Theme.background)
        // Library edits register with this window's undo manager (Edit ▸ Undo).
        .onAppear { store.undoManager = undoManager }
        .onChange(of: undoManager) { store.undoManager = $0 }
        .onReceive(NotificationCenter.default.publisher(for: .vaultOpenURLs)) { note in
            if let urls = note.object as? [URL] {
                store.addSourcesInContext(urls)
            }
        }
        .alert("Source", isPresented: Binding(
            get: { store.sourceMessage != nil },
            set: { if !$0 { store.sourceMessage = nil } })) {
            Button("OK", role: .cancel) { store.sourceMessage = nil }
        } message: {
            Text(store.sourceMessage ?? "")
        }
    }

    private var mainArea: some View {
        HStack(spacing: 0) {
            page.frame(maxWidth: .infinity, maxHeight: .infinity)

            if store.detailItemID != nil {
                Rectangle().fill(Theme.stroke).frame(width: 1)
                DetailPanel()
                    .frame(width: 360)
                    // Reduce Motion: cross-fade instead of sliding in.
                    .transition(reduceMotion ? .opacity : .move(edge: .trailing))
            }
        }
        .animation(.easeOut(duration: reduceMotion ? 0.15 : 0.22), value: store.detailItemID)
        .background(Theme.background)
        .ignoresSafeArea(.container, edges: .top)
    }

    @ViewBuilder
    private var page: some View {
        // A project opens on its own steps (Footage → Log → Selects → Sketch → Hand Off).
        if case .project(let pid) = store.sidebarSelection {
            ProjectView(projectID: pid).id(pid)
        } else {
            LibraryPage()
        }
    }
}

// MARK: - Library

/// Every clip added outside a project: grid, timeline or map, with filters.
private struct LibraryPage: View {
    @EnvironmentObject private var store: LibraryStore

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: Theme.headerHeight)
            FilterBar()
            ForEach(store.globalSources.filter(\.needsAccess)) { source in
                NoticeLine(text: "macOS needs you to pick “\(source.label)” again before The Vault can read it.",
                           dot: Theme.warning) {
                    Button("Locate…") { SourcePicker.relocate(source, into: store) }.buttonStyle(.quiet)
                }
            }
            if !offlineInView.isEmpty {
                NoticeLine(text: offlineInView.count == 1
                           ? "\(offlineInView[0].label) is disconnected. Plug it in, or locate a copy of its folder."
                           : "\(offlineInView.count) sources are disconnected (\(offlineInView.map(\.label).joined(separator: ", "))). Plug them in, or locate copies from Sources.",
                           dot: Theme.offline) {
                    if offlineInView.count == 1 {
                        Button("Locate…") { SourcePicker.relocate(offlineInView[0], into: store) }.buttonStyle(.quiet)
                    }
                }
            }
            if store.isIndexing || store.isAnalyzing { progressLine }
            Group {
                switch store.viewMode {
                case .grid:     MediaGridView()
                case .timeline: TimelineView()
                case .map:      MapBrowserView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .overlay(alignment: .top) { header }
    }

    private var header: some View {
        PageHeader {
            HStack(spacing: 14) {
                Text(title).font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary).lineLimit(1)
                scopeMenu
                Picker("View", selection: $store.viewMode) {
                    ForEach(BrowserViewMode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().controlSize(.small).fixedSize()
            }
        } trailing: {
            sortMenu
            Tray {
                TrayMenu(title: "Analyze", help: "Check footage on this Mac for blur, shake, dark shots and content") {
                    Button("Analyze Selected (\(store.selection.count))") { store.analyze(store.selection, force: false) }
                        .disabled(store.selection.isEmpty)
                    Button("Analyze All Shown") { store.analyze(Set(store.filteredItems.map(\.id)), force: false) }
                    Divider()
                    Button("Re-analyze Selected") { store.analyze(store.selection, force: true) }
                        .disabled(store.selection.isEmpty)
                }
                .disabled(store.isAnalyzing)
                KeyButton("Add Source", shortcut: Shortcut("o"), role: .primary, registersShortcut: false,
                          help: "Add a folder or card to the library (⌘O)") {
                    SourcePicker.present(into: store)
                }
            }
        }
    }

    /// Disconnected library sources whose clips are on screen.
    private var offlineInView: [Source] {
        let offline = store.globalSources.filter { !$0.isAvailable && !$0.needsAccess }
        if case .source(let id) = store.sidebarSelection { return offline.filter { $0.id == id } }
        return offline
    }

    private var title: String {
        switch store.sidebarSelection {
        case .untagged: return "Untagged"
        case .source(let id): return store.source(id)?.label ?? "Library"
        case .tag(let id): return store.tag(id)?.name ?? "Library"
        default: return "Library"
        }
    }

    /// Library sources live here, not in the sidebar.
    private var scopeMenu: some View {
        Menu {
            Button("All Media") { store.sidebarSelection = .allMedia }
            Button("Untagged") { store.sidebarSelection = .untagged }
            if !store.globalSources.isEmpty {
                Divider()
                ForEach(store.globalSources) { source in
                    Menu(source.isAvailable ? source.label
                         : "\(source.label) (\(source.needsAccess ? "needs access" : "disconnected"))") {
                        Button("Show Clips") { store.sidebarSelection = .source(source.id) }
                        if !source.isAvailable {
                            Button("Locate Folder…") { SourcePicker.relocate(source, into: store) }
                        }
                        Button("Reveal in Finder") { NSWorkspace.shared.reveal([source.url]) }
                        Button("Re-index") { store.reindexSource(source.id) }.disabled(!source.isAvailable)
                        Divider()
                        Button("Remove Source", role: .destructive) { store.removeSource(source.id) }
                    }
                }
            }
        } label: {
            Text("Sources").font(.system(size: 12, weight: .medium))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .foregroundStyle(Theme.textSecondary)
        .help("Show all media, untagged clips, or one source")
    }

    private var sortMenu: some View {
        IconMenu(systemImage: "arrow.up.arrow.down", label: "Sort: \(store.filter.sortKey.rawValue)") {
            ForEach(SortKey.allCases) { key in
                Button {
                    if store.filter.sortKey == key {
                        store.filter.sortDirection = store.filter.sortDirection.toggled
                    } else {
                        store.filter.sortKey = key
                    }
                } label: {
                    if store.filter.sortKey == key {
                        Label(key.rawValue, systemImage: store.filter.sortDirection.symbolName)
                    } else {
                        Text(key.rawValue)
                    }
                }
            }
        }
    }

    private var progressLine: some View {
        HStack(spacing: 8) {
            ProgressView(value: store.isIndexing ? store.indexingProgress : store.analysisProgress)
                .frame(width: 120)
            Text(store.isIndexing ? store.indexingStatusText : store.analysisStatusText)
                .lineLimit(1)
        }
        .font(.caption).foregroundStyle(Theme.textSecondary)
        .padding(.horizontal, 16).padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface)
    }
}
