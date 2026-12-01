//
//  AppUpdater.swift
//  The Vault
//
//  Updates, the way most Mac apps outside the App Store do them: Sparkle checks
//  the feed on the project website once a day, and when there's a new version
//  shows its release notes with Install Update / Remind Me Later / Skip.
//
//  Every update is signed twice and Sparkle refuses one that fails either
//  check: the download with the project's EdDSA key (SUPublicEDKey in
//  Info.plist), and the app inside with the same certificate as this copy.
//  The check sends nothing about the user or their footage.
//

import SwiftUI
import Sparkle

@MainActor
final class AppUpdater: ObservableObject {
    static let shared = AppUpdater()

    private let controller: SPUStandardUpdaterController
    @Published private(set) var canCheckForUpdates = false
    @Published var automaticallyChecks: Bool {
        didSet { controller.updater.automaticallyChecksForUpdates = automaticallyChecks }
    }

    private init() {
        controller = SPUStandardUpdaterController(startingUpdater: true,
                                                  updaterDelegate: nil,
                                                  userDriverDelegate: nil)
        automaticallyChecks = controller.updater.automaticallyChecksForUpdates
        controller.updater.publisher(for: \.canCheckForUpdates)
            .receive(on: DispatchQueue.main)
            .assign(to: &$canCheckForUpdates)
    }

    func checkForUpdates() { controller.checkForUpdates(nil) }

    var lastCheck: Date? { controller.updater.lastUpdateCheckDate }
}

/// The Vault ▸ Check for Updates…
struct CheckForUpdatesButton: View {
    @ObservedObject private var updater = AppUpdater.shared

    var body: some View {
        Button("Check for Updates…") { updater.checkForUpdates() }
            .disabled(!updater.canCheckForUpdates)
    }
}

/// Settings ▸ Privacy: the update check is a network call, so it's listed with
/// the others and can be turned off.
struct UpdateSettingsSection: View {
    @ObservedObject private var updater = AppUpdater.shared

    var body: some View {
        Toggle("Check for updates automatically", isOn: $updater.automaticallyChecks)
        Text("Once a day The Vault asks the project website whether a newer version exists. Nothing about you or your footage is sent. You can always check from The Vault ▸ Check for Updates….")
            .font(.caption).foregroundStyle(Theme.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
