//
//  TheVaultApp.swift
//  The Vault
//
//  App entry point. Owns the LibraryStore and VolumeMonitor and wires the
//  main window scene. Dark-mode-first, single-window media browser.
//

import SwiftUI

@main
struct TheVaultApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    @StateObject private var store = LibraryStore()
    @StateObject private var settings = AppSettings()
    @StateObject private var volumeMonitor = VolumeMonitor()

    init() {
        // First sandboxed launch: copy the existing library into the container
        // before LibraryStore / AppSettings read it.
        SandboxMigration.runIfNeeded()
        // Start the updater (scheduled checks begin here).
        _ = AppUpdater.shared
        #if DEBUG
        // `--slate-debug report.txt files…` runs the slate detector and quits
        // before any window or library is created (developer tool only).
        SlateDebugRunner.runIfRequested()
        #endif
    }

    var body: some Scene {
        Window("The Vault", id: "main") {
            RootView()
                .environmentObject(store)
                .environmentObject(settings)
                .frame(minWidth: 1040, minHeight: 680)
                .preferredColorScheme(.dark)
                .onAppear {
                    volumeMonitor.onChange = { store.refreshSourceAvailability() }
                    volumeMonitor.start()
                    syncAnalysisPreferences()
                }
                .onChange(of: settings.autoAnalyzeOnImport) { _ in syncAnalysisPreferences() }
                .onChange(of: settings.highPrecisionMotion) { _ in syncAnalysisPreferences() }
                .onChange(of: settings.lookUpPlaceNames) { _ in syncAnalysisPreferences() }
        }
        // No title bar: each page's header is the top edge (and the drag area),
        // so the window has one bar of chrome instead of two.
        .windowStyle(.hiddenTitleBar)
        .commands {
            VaultCommands(store: store)
        }

        Settings {
            SettingsView().environmentObject(settings).environmentObject(store)
        }
    }

    /// Push the user's analysis preferences into the store so the auto-pass
    /// after import respects them.
    private func syncAnalysisPreferences() {
        store.autoAnalyzeOnImport = settings.autoAnalyzeOnImport
        store.highPrecisionMotion = settings.highPrecisionMotion
        store.lookUpPlaceNames = settings.lookUpPlaceNames
    }
}

/// Menu-bar commands (File ▸ Add Source…, view switching, selection utilities).
struct VaultCommands: Commands {
    @ObservedObject var store: LibraryStore
    /// Present while the Sketch tab is on screen.
    @FocusedValue(\.sketchCommands) private var sketch
    /// Present while a film's Log step is on screen.
    @FocusedValue(\.logCommands) private var log

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            CheckForUpdatesButton()
        }
        CommandGroup(replacing: .newItem) {
            Button("Add Source…") { SourcePicker.present(into: store) }
                .keyboardShortcut("o", modifiers: .command)
        }
        // In the system View menu (not a second one). The sidebar item is ours so
        // its label always matches what the window shows.
        CommandGroup(replacing: .sidebar) {
            Button(store.sidebarHidden ? "Show Sidebar" : "Hide Sidebar") { store.sidebarHidden.toggle() }
                .keyboardShortcut("s", modifiers: [.control, .command])
                .disabled(store.route != .browser)
            Divider()
            Button("Home") { store.route = .home }
                .keyboardShortcut("h", modifiers: [.command, .shift])
            Divider()
            ForEach(BrowserViewMode.allCases) { mode in
                Button(mode.rawValue) { store.viewMode = mode }
            }
        }
        CommandGroup(replacing: .help) {
            Button("The Vault Tutorial") {
                TutorialPrompt.show(onNewProject: {
                    store.route = .home
                    DispatchQueue.main.async {
                        NotificationCenter.default.post(name: .vaultShowNewProject, object: nil)
                    }
                })
            }
            Button("The Vault Website") { NSWorkspace.shared.open(Tutorial.websiteURL) }
            Divider()
            Button("Report a Bug or Send Feedback…") { BugReport.compose(store: store) }
            Divider()
            Button("Set Up AI (Claude, GPT or Gemini)…") { AppSettingsWindow.open(tab: .ai) }
        }
        CommandMenu("Log") {
            Button("Next Clip to Check") { log?.nextUnsure() }
                .keyboardShortcut("]", modifiers: .command)
                .disabled(log?.hasUnsure != true)
            Button("Previous Clip to Check") { log?.previousUnsure() }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(log?.hasUnsure != true)
            Divider()
            Button("Edit Slate…") { log?.edit() }
                .keyboardShortcut("e", modifiers: .command)
                .disabled(log?.canEdit != true)
            Button("Circle Take") { log?.toggleCircle() }
                .keyboardShortcut("k", modifiers: .command)
                .disabled(log?.hasSelection != true)
            Button("Mark NG") { log?.toggleNG() }
                .keyboardShortcut("k", modifiers: [.command, .shift])
                .disabled(log?.hasSelection != true)
            Button("Mark Usable") { log?.setKeeper(.usable) }
                .disabled(log?.hasSelection != true)
            Divider()
            Button("Set Location…") { log?.setLocation?() }
                .keyboardShortcut("l", modifiers: .command)
                .disabled(log?.hasSelection != true || log?.setLocation == nil)
            Menu("Shot Size") {
                ForEach(Array((log?.shotSizes ?? ShotSize.defaults).prefix(9).enumerated()), id: \.offset) { i, size in
                    Button(ShotSize.longName(size).map { "\(size) — \($0)" } ?? size) { log?.setShotSize(size) }
                        .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .control)
                }
                Divider()
                Button("None") { log?.setShotSize(nil) }
                    .keyboardShortcut("0", modifiers: .control)
            }
            .disabled(log?.hasSelection != true)
        }
        CommandMenu("Sketch") {
            Button("New Section") { sketch?.addSection() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(sketch == nil)
            Button("Add Card") { sketch?.addCard() }
                .keyboardShortcut("n", modifiers: [.command, .option])
                .disabled(sketch == nil)
            Divider()
            Button("Move Block Left") { sketch?.moveLeft() }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                .disabled(sketch?.canMove != true)
            Button("Move Block Right") { sketch?.moveRight() }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                .disabled(sketch?.canMove != true)
            Button("Group Selection…") { sketch?.group() }
                .keyboardShortcut("g", modifiers: .command)
                .disabled(sketch?.canGroup != true)
            Button("Ungroup") { sketch?.ungroup() }
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .disabled(sketch?.canUngroup != true)
            Button("Delete Selection") { sketch?.delete() }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(sketch?.canDelete != true)
            Divider()
            Button("Show/Hide Bin") { sketch?.toggleBin() }
                .keyboardShortcut("b", modifiers: [.command, .option])
                .disabled(sketch == nil)
        }
        CommandMenu("Selection") {
            // In the Sketch, ⌘A selects every block; elsewhere, every clip shown.
            Button("Select All") { if let sketch { sketch.selectAll() } else { store.selectAll() } }
                .keyboardShortcut("a", modifiers: .command)
            Button("Deselect All") { store.clearSelection() }
                .keyboardShortcut("a", modifiers: [.command, .shift])
            Divider()
            Button("Reveal in Finder") {
                NSWorkspace.shared.reveal(store.selectedURLs)
            }.keyboardShortcut("r", modifiers: [.command, .shift])
            Button("Copy File Paths") {
                NSPasteboard.general.writeFileURLs(store.selectedURLs)
            }.keyboardShortcut("c", modifiers: [.command, .shift])
        }
    }
}
