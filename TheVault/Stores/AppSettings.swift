//
//  AppSettings.swift
//  The Vault
//
//  User preferences that aren't part of the media index: AI provider keys
//  (stored in Keychain, only their presence exposed here), which model each AI
//  task uses, and analysis options.
//

import Foundation
import SwiftUI

@MainActor
final class AppSettings: ObservableObject {
    /// Run the free on-device analysis pass automatically as media is imported.
    @Published var autoAnalyzeOnImport: Bool {
        didSet { defaults.set(autoAnalyzeOnImport, forKey: Keys.autoAnalyze) }
    }

    /// Use precise (slower) optical-flow motion instead of the fast frame-diff.
    @Published var highPrecisionMotion: Bool {
        didSet { defaults.set(highPrecisionMotion, forKey: Keys.highPrecisionMotion) }
    }

    /// Spend AI credits automatically after import (off by default so the
    /// user controls when credits are used — Phase 5).
    @Published var autoEnhanceWithAI: Bool {
        didSet { defaults.set(autoEnhanceWithAI, forKey: Keys.autoEnhance) }
    }

    /// Reverse-geocode GPS-tagged clips into place names. Sends coordinates to Apple.
    @Published var lookUpPlaceNames: Bool {
        didSet { defaults.set(lookUpPlaceNames, forKey: Keys.lookUpPlaceNames) }
    }

    private let defaults: UserDefaults

    private enum Keys {
        static let autoAnalyze = "autoAnalyzeOnImport"
        static let highPrecisionMotion = "highPrecisionMotion"
        static let autoEnhance = "autoEnhanceWithAI"
        static let lookUpPlaceNames = "lookUpPlaceNames"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.autoAnalyzeOnImport = defaults.object(forKey: Keys.autoAnalyze) as? Bool ?? false
        self.highPrecisionMotion = defaults.bool(forKey: Keys.highPrecisionMotion)
        self.autoEnhanceWithAI = defaults.bool(forKey: Keys.autoEnhance)
        self.lookUpPlaceNames = defaults.object(forKey: Keys.lookUpPlaceNames) as? Bool ?? true
        // Presence only — reading a secret here would prompt for the login
        // keychain password on every launch.
        loadAIState()
    }

    // MARK: - AI providers and keys

    /// Which providers have a key in the Keychain (presence only).
    @Published private(set) var keyStored: [AIProvider: Bool] = [:]
    /// The provider + model chosen for each task, or nil for "off".
    @Published private(set) var choices: [AITask: (provider: AIProvider, model: String)] = [:]
    /// Models each key can use, fetched live (Settings ▸ AI).
    @Published private(set) var models: [AIProvider: [String]] = [:]
    @Published private(set) var modelListError: [AIProvider: String] = [:]

    var hasAnyKey: Bool { keyStored.values.contains(true) }

    func hasKey(_ provider: AIProvider) -> Bool { keyStored[provider] ?? false }

    /// A task is usable when it has a model and that provider's key is stored.
    func isReady(_ task: AITask) -> Bool {
        guard let c = choices[task] else { return false }
        return hasKey(c.provider)
    }

    /// "Claude", "GPT" or "Gemini" for button labels ("Ask Claude").
    func providerName(for task: AITask) -> String { choices[task]?.provider.shortName ?? "AI" }

    /// Everything needed to call the model for a task, reading the key now.
    /// The read happens off the main thread: after an update macOS may ask for
    /// the Mac password before releasing the key, and the app must stay
    /// responsive while that prompt is up.
    func aiConfig(for task: AITask) async -> AIConfig? {
        guard let c = choices[task], let key = await Self.readKey(c.provider) else { return nil }
        return AIConfig(provider: c.provider, model: c.model, apiKey: key)
    }

    /// Read a stored key without blocking the main thread.
    nonisolated static func readKey(_ provider: AIProvider) async -> String? {
        let account = provider.keychainAccount
        return await Task.detached(priority: .userInitiated) { KeychainStore.get(account: account) }.value
    }

    func saveKey(_ key: String, for provider: AIProvider) {
        KeychainStore.set(key, account: provider.keychainAccount)
        keyStored[provider] = KeychainStore.exists(account: provider.keychainAccount)
        guard hasKey(provider) else { return }
        // First key for a task: suggest this provider's fast model for frame
        // jobs and its most accurate one for the structure.
        let s = AIModelCatalog.suggestion(for: provider)
        for task in AITask.allCases where choices[task] == nil || !hasKey(choices[task]!.provider) {
            setChoice(task, provider: provider, model: task.suggestsAccurate ? s.accurate : s.fast)
        }
        Task { await refreshModels(provider) }
    }

    func clearKey(for provider: AIProvider) {
        KeychainStore.delete(account: provider.keychainAccount)
        keyStored[provider] = false
        models[provider] = nil
        for task in AITask.allCases where choices[task]?.provider == provider {
            // Move to another provider that still has a key, or switch off.
            if let other = AIProvider.allCases.first(where: { hasKey($0) }) {
                let s = AIModelCatalog.suggestion(for: other)
                setChoice(task, provider: other, model: task.suggestsAccurate ? s.accurate : s.fast)
            } else {
                setChoice(task, provider: nil, model: nil)
            }
        }
    }

    func setChoice(_ task: AITask, provider: AIProvider?, model: String?) {
        let key = "ai.task.\(task.rawValue)"
        if let provider, let model, !model.isEmpty {
            choices[task] = (provider, model)
            defaults.set("\(provider.rawValue)|\(model)", forKey: key)
        } else {
            choices[task] = nil
            defaults.removeObject(forKey: key)
        }
    }

    /// Fetch the models this key can use. Needs the key, so it may prompt for
    /// the Keychain once; only called from Settings or right after saving a key.
    func refreshModels(_ provider: AIProvider) async {
        guard let key = await Self.readKey(provider) else { return }
        do {
            let list = try await AIClient.listModels(provider, apiKey: key)
            models[provider] = list
            modelListError[provider] = nil
            // A suggested model this key can't use: fall back to one it can.
            for task in AITask.allCases {
                guard let c = choices[task], c.provider == provider, !list.isEmpty, !list.contains(c.model) else { continue }
                let want = task.suggestsAccurate ? ["opus", "pro", "terra", "astra", "sonnet"] : ["haiku", "flash", "luna", "mini"]
                if let pick = list.first(where: { m in want.contains { m.contains($0) } }) ?? list.first {
                    setChoice(task, provider: provider, model: pick)
                }
            }
        } catch {
            modelListError[provider] = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func loadAIState() {
        for p in AIProvider.allCases { keyStored[p] = KeychainStore.exists(account: p.keychainAccount) }
        for task in AITask.allCases {
            guard let raw = defaults.string(forKey: "ai.task.\(task.rawValue)") else { continue }
            let parts = raw.split(separator: "|", maxSplits: 1).map(String.init)
            if parts.count == 2, let p = AIProvider(rawValue: parts[0]) { choices[task] = (p, parts[1]) }
        }
        // Upgrading from the Claude-only version: keep Claude on, on current models.
        if choices.isEmpty, hasKey(.anthropic) {
            let s = AIModelCatalog.suggestion(for: .anthropic)
            for task in AITask.allCases {
                setChoice(task, provider: .anthropic, model: task.suggestsAccurate ? s.accurate : s.fast)
            }
        }
    }
}
