//
//  ClaudeConsent.swift
//  The Vault
//
//  Every action that sends something to Anthropic says exactly what, first.
//  Footage shows people, homes and screens, and on-set audio holds actors'
//  dialogue, so the default is to ask. "Always Send" turns the question off
//  (Settings ▸ Privacy turns it back on).
//

import SwiftUI

/// A pending send, described in plain words.
struct ClaudeSend: Identifiable {
    let id = UUID()
    /// "the first seconds of 12 clips and what was said on set"
    let what: String
    let perform: () -> Void
}

enum ClaudeConsent {
    static let askKey = "claude.askBeforeSending"

    /// Run now if the user turned the question off; otherwise ask.
    static func request(_ send: ClaudeSend, pending: Binding<ClaudeSend?>) {
        let ask = UserDefaults.standard.object(forKey: askKey) as? Bool ?? true
        if ask { pending.wrappedValue = send } else { send.perform() }
    }
}

extension View {
    /// Shows the "send to Anthropic?" question for `pending`.
    func claudeConsent(_ pending: Binding<ClaudeSend?>) -> some View {
        alert("Send to Anthropic?", isPresented: Binding(
            get: { pending.wrappedValue != nil },
            set: { if !$0 { pending.wrappedValue = nil } })) {
            Button("Send") { pending.wrappedValue?.perform(); pending.wrappedValue = nil }
            Button("Always Send") {
                UserDefaults.standard.set(false, forKey: ClaudeConsent.askKey)
                pending.wrappedValue?.perform(); pending.wrappedValue = nil
            }
            Button("Cancel", role: .cancel) { pending.wrappedValue = nil }
        } message: {
            Text("This sends \(pending.wrappedValue?.what ?? "data") to Claude, using your API credits. "
                 + "Nothing else leaves your Mac.")
        }
    }
}
