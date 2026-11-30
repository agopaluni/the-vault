//
//  AIConsent.swift
//  The Vault
//
//  Every action that sends something to an AI provider says exactly what, and
//  to whom, first. Footage shows people, homes and screens, and on-set audio
//  holds actors' dialogue, so the default is to ask. "Always Send" turns the
//  question off (Settings ▸ Privacy turns it back on).
//

import SwiftUI

/// A pending send, described in plain words.
struct AISend: Identifiable {
    let id = UUID()
    /// The company that receives it ("Anthropic", "OpenAI", "Google").
    let company: String
    /// The model name, shown so the user knows what they're paying for.
    let model: String
    /// "the first seconds of 12 clips and what was said on set"
    let what: String
    let perform: () -> Void

    init(to config: AIConfig?, what: String, perform: @escaping () -> Void) {
        company = config?.provider.company ?? "the AI provider"
        model = config?.model ?? ""
        self.what = what
        self.perform = perform
    }
}

enum AIConsent {
    /// Kept from the Claude-only version so an existing choice carries over.
    static let askKey = "claude.askBeforeSending"

    /// Run now if the user turned the question off; otherwise ask.
    static func request(_ send: AISend, pending: Binding<AISend?>) {
        let ask = UserDefaults.standard.object(forKey: askKey) as? Bool ?? true
        if ask { pending.wrappedValue = send } else { send.perform() }
    }
}

extension View {
    /// Shows the "send to …?" question for `pending`.
    func aiConsent(_ pending: Binding<AISend?>) -> some View {
        alert("Send to \(pending.wrappedValue?.company ?? "AI")?", isPresented: Binding(
            get: { pending.wrappedValue != nil },
            set: { if !$0 { pending.wrappedValue = nil } })) {
            Button("Send") { pending.wrappedValue?.perform(); pending.wrappedValue = nil }
            Button("Always Send") {
                UserDefaults.standard.set(false, forKey: AIConsent.askKey)
                pending.wrappedValue?.perform(); pending.wrappedValue = nil
            }
            Button("Cancel", role: .cancel) { pending.wrappedValue = nil }
        } message: {
            let send = pending.wrappedValue
            Text("This sends \(send?.what ?? "data") to \(send?.company ?? "the provider")"
                 + (send.map { $0.model.isEmpty ? "" : " (\($0.model))" } ?? "")
                 + ", using your API credits. Nothing else leaves your Mac.")
        }
    }
}
