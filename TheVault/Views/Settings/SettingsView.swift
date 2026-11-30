//
//  SettingsView.swift
//  The Vault
//
//  Preferences window (⌘,): analysis options, AI providers and models, privacy.
//

import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var store: LibraryStore
    @State private var confirmClear = false
    @AppStorage(AIConsent.askKey) private var askBeforeSending = true

    var body: some View {
        TabView {
            analysisTab
                .tabItem { Label("Analysis", systemImage: "wand.and.stars") }
            AISettingsView()
                .tabItem { Label("AI", systemImage: "key") }
            privacyTab
                .tabItem { Label("Privacy", systemImage: "hand.raised") }
        }
        .frame(width: 600, height: 560)
        .background(Theme.background)
    }

    // MARK: Analysis

    private var analysisTab: some View {
        Form {
            Toggle("Analyze footage on import", isOn: $settings.autoAnalyzeOnImport)
            Text("Runs the free, on-device pass (mistake & quality flags, content tags) as media is indexed. No credits are used.")
                .font(.caption)
                .foregroundStyle(Theme.textTertiary)

            Divider()

            Toggle("High-precision motion analysis", isOn: $settings.highPrecisionMotion)
            Text("Uses optical flow instead of the fast frame-difference estimate. More accurate shake/motion detection, but slower on large libraries.")
                .font(.caption)
                .foregroundStyle(Theme.textTertiary)
        }
        .padding(20)
    }

    // MARK: Privacy

    private var privacyTab: some View {
        Form {
            Toggle("Look up place names for GPS-tagged clips", isOn: $settings.lookUpPlaceNames)
            Text("Sends each clip's coordinates to Apple to name the place (e.g. “Brooklyn, Prospect Park”). Off: no location leaves your Mac.")
                .font(.caption).foregroundStyle(Theme.textTertiary)

            Divider()

            Toggle("Ask before sending anything to an AI provider", isOn: $askBeforeSending)
            Text("Each AI action says what it sends (frames, transcripts, script text) and to whom before it goes.")
                .font(.caption).foregroundStyle(Theme.textTertiary)

            Divider()

            HStack {
                Text("Saved transcripts")
                Spacer()
                Button("Clear (\(store.transcriptCount))…") { confirmClear = true }
                    .disabled(store.transcriptCount == 0)
            }
            Text("Speech heard on set — slate callouts and dialogue — is transcribed on this Mac and kept in the library file to match takes to the script. Clearing keeps every slate reading; script matching listens again when needed.")
                .font(.caption).foregroundStyle(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
        .confirmationDialog("Clear transcripts from \(store.transcriptCount) clips?",
                            isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear Transcripts", role: .destructive) { store.clearSavedTranscripts() }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Scene and take names stay. This can't be undone, but nothing is lost that can't be read again from the footage.")
        }
    }

}
