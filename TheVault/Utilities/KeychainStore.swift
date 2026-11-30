//
//  KeychainStore.swift
//  The Vault
//
//  Minimal wrapper over the macOS Keychain for storing the Claude API key.
//  The raw key never touches UserDefaults or the on-disk index — only its
//  presence is surfaced to the UI.
//

import Foundation
import Security

enum KeychainStore {
    private static let service = "com.atharvgopaluni.thevault.anthropic"
    /// Name used before the app had its own bundle ID. Read once, copied to
    /// `service`, then deleted (SEC-03).
    private static let legacyService = "com.thevault.apikey"

    /// Store (or replace) a secret for `account`. Empty string deletes it.
    @discardableResult
    static func set(_ value: String, account: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return delete(account: account) }
        guard let data = trimmed.data(using: .utf8) else { return false }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        // Upsert: try update first, fall back to add.
        let attributes: [String: Any] = [kSecValueData as String: data]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess { return true }
        if updateStatus == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            return SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess
        }
        return false
    }

    /// Whether a secret is stored for `account`, WITHOUT reading its value.
    /// Attribute-only lookups don't need the item's access-control approval,
    /// so this never triggers the "wants to use your confidential information"
    /// password prompt. Use it for UI state; call `get` only when the secret is
    /// actually needed (e.g. to make an API call).
    static func exists(account: String) -> Bool {
        exists(account: account, service: service) || exists(account: account, service: legacyService)
    }

    private static func exists(account: String, service: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        return SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess
    }

    static func get(account: String) -> String? {
        if let value = get(account: account, service: service) { return value }
        // One-time move from the old item name.
        guard let legacy = get(account: account, service: legacyService) else { return nil }
        if set(legacy, account: account) { delete(account: account, service: legacyService) }
        return legacy
    }

    private static func get(account: String, service: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let string = String(data: data, encoding: .utf8) else { return nil }
        return string
    }

    @discardableResult
    static func delete(account: String) -> Bool {
        let a = delete(account: account, service: service)
        let b = delete(account: account, service: legacyService)
        return a && b
    }

    @discardableResult
    private static func delete(account: String, service: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}
