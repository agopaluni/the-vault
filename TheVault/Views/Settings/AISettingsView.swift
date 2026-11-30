//
//  AISettingsView.swift
//  The Vault
//
//  Settings ▸ AI: bring a key for Claude, GPT or Gemini (or several), then
//  choose which model does each job. Everything in the app works without any
//  of this; these only power Ask AI, Tag Content and Refine Structure.
//

import SwiftUI

struct AISettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @State private var drafts: [AIProvider: String] = [:]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Optional. Add a key for the provider you already use; it's kept in your Mac's Keychain and only sent to that provider.")
                    .font(.callout).foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(spacing: 0) {
                    ForEach(AIProvider.allCases) { keyRow($0) }
                }
                .background(RoundedRectangle(cornerRadius: 8).fill(Theme.surface))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.stroke))

                VStack(alignment: .leading, spacing: 6) {
                    Text("Models").font(.headline)
                    Text("A better model gets you better results. Small, fast models are cheap and fine for clear slates and simple tagging. Larger models read the hard ones far more reliably — motion blur, a slate half out of frame, handwriting, a mumbled take number — but cost more per clip and take longer. Start small and switch up for clips that come back unsure.")
                        .font(.caption).foregroundStyle(Theme.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                VStack(spacing: 0) {
                    ForEach(AITask.allCases) { taskRow($0) }
                }
                .background(RoundedRectangle(cornerRadius: 8).fill(Theme.surface))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.stroke))

                Toggle("Tag new imports with AI automatically", isOn: $settings.autoEnhanceWithAI)
                    .disabled(!settings.isReady(.tagging))
                Text("Off (recommended): AI runs only when you choose it, so you decide when credits are spent.")
                    .font(.caption).foregroundStyle(Theme.textTertiary)
            }
            .padding(20)
        }
        // Lists of models each key can use (reads the key, so only here).
        .task {
            for p in AIProvider.allCases where settings.hasKey(p) && settings.models[p] == nil {
                await settings.refreshModels(p)
            }
        }
    }

    private func keyRow(_ provider: AIProvider) -> some View {
        let stored = settings.hasKey(provider)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle().fill(stored ? Theme.online : Theme.offline).frame(width: 8, height: 8)
                    .accessibilityHidden(true)
                Text("\(provider.shortName)").font(.system(size: 13, weight: .semibold))
                Text(provider.company).font(.caption).foregroundStyle(Theme.textTertiary)
                Spacer()
                Link("Get a key", destination: provider.keysURL).font(.caption)
            }
            HStack(spacing: 8) {
                SecureField(stored ? "Key stored — paste a new one to replace it" : provider.keyPlaceholder,
                            text: Binding(get: { drafts[provider] ?? "" }, set: { drafts[provider] = $0 }))
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("\(provider.company) API key")
                Button("Save") {
                    settings.saveKey(drafts[provider] ?? "", for: provider)
                    drafts[provider] = ""
                }
                .disabled((drafts[provider] ?? "").trimmingCharacters(in: .whitespaces).isEmpty)
                if stored {
                    Button("Remove", role: .destructive) { settings.clearKey(for: provider) }
                }
            }
            if let error = settings.modelListError[provider] {
                Text(error).font(.caption).foregroundStyle(Theme.warning)
            }
        }
        .padding(12)
        .overlay(alignment: .bottom) {
            if provider != AIProvider.allCases.last { Rectangle().fill(Theme.stroke).frame(height: 1) }
        }
    }

    private func taskRow(_ task: AITask) -> some View {
        let current = settings.choices[task]
        return HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(task.title).font(.system(size: 13, weight: .semibold))
                Text(task.detail).font(.caption).foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                if let current {
                    Text(AIModelCatalog.tier(current.model)
                         + (AIModelCatalog.price(current.model).map { String(format: " · $%.2f / $%.2f per million tokens in/out", $0.input, $0.output) } ?? ""))
                        .font(.caption2).foregroundStyle(Theme.textTertiary)
                }
            }
            Spacer(minLength: 8)
            Picker("", selection: Binding(
                get: { current.map { "\($0.provider.rawValue)|\($0.model)" } ?? "" },
                set: { value in
                    let parts = value.split(separator: "|", maxSplits: 1).map(String.init)
                    if parts.count == 2, let p = AIProvider(rawValue: parts[0]) {
                        settings.setChoice(task, provider: p, model: parts[1])
                    } else {
                        settings.setChoice(task, provider: nil, model: nil)
                    }
                })) {
                Text("Off").tag("")
                ForEach(AIProvider.allCases.filter { settings.hasKey($0) }) { provider in
                    Section(provider.shortName) {
                        ForEach(modelOptions(provider, including: current), id: \.self) { model in
                            Text("\(model) — \(AIModelCatalog.tier(model))").tag("\(provider.rawValue)|\(model)")
                        }
                    }
                }
            }
            .labelsHidden()
            .frame(width: 250)
            .disabled(!settings.hasAnyKey)
            .accessibilityLabel("Model for \(task.title)")
        }
        .padding(12)
        .overlay(alignment: .bottom) {
            if task != AITask.allCases.last { Rectangle().fill(Theme.stroke).frame(height: 1) }
        }
    }

    /// The live list when we have it, else the suggestions; the current pick always included.
    private func modelOptions(_ provider: AIProvider, including current: (provider: AIProvider, model: String)?) -> [String] {
        let s = AIModelCatalog.suggestion(for: provider)
        var list = settings.models[provider] ?? [s.fast, s.accurate]
        if let current, current.provider == provider, !list.contains(current.model) { list.insert(current.model, at: 0) }
        var seen = Set<String>()
        return list.filter { seen.insert($0).inserted }
    }
}
