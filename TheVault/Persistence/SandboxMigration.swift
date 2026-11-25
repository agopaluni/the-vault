//
//  SandboxMigration.swift
//  The Vault
//
//  One-time move of an existing library into the App Sandbox container.
//
//  Before the sandbox, the index lived in ~/Library/Application Support/The
//  Vault, thumbnails in ~/Library/Caches/The Vault and settings in
//  ~/Library/Preferences/com.thevault.TheVault.plist. A sandboxed app gets its
//  own ~/Library inside ~/Library/Containers/<bundle id>/Data, so on the first
//  sandboxed launch those are COPIED in (the entitlements grant read-only
//  access to exactly those three locations for this). The originals are left
//  where they are as the backup, and the container also keeps
//  VaultIndex.pre-sandbox-backup.json.
//
//  Folder access is NOT migrated here: bookmarks saved before the sandbox may
//  not open, and those sources are flagged so the user is asked to pick the
//  folder again (see SourceAccess / SourceAccessSheet).
//

import Foundation

enum SandboxMigration {
    /// Settings were saved under this bundle ID before the sandbox.
    static let legacyBundleID = "com.thevault.TheVault"
    static let markerName = "SandboxMigration.json"
    static let backupName = "VaultIndex.pre-sandbox-backup.json"

    /// Set when the old library exists but couldn't be copied; shown to the user.
    private(set) static var problem: String?

    /// The user's real home folder (inside the sandbox, NSHomeDirectory() is the container).
    static var realHome: URL {
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: dir), isDirectory: true)
        }
        return URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
    }

    static func runIfNeeded() {
        guard SourceAccess.isSandboxed else { return }
        let fm = FileManager.default
        guard let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first,
              let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask).first else { return }

        let library = realHome.appendingPathComponent("Library", isDirectory: true)
        let legacySupport = library.appendingPathComponent("Application Support/The Vault", isDirectory: true)
        let legacyThumbs = library.appendingPathComponent("Caches/The Vault/Thumbnails", isDirectory: true)
        let legacyPrefs = library.appendingPathComponent("Preferences/\(legacyBundleID).plist")

        let newSupport = support.appendingPathComponent("The Vault", isDirectory: true)
        let newThumbs = caches.appendingPathComponent("The Vault/Thumbnails", isDirectory: true)
        guard newSupport.standardizedFileURL.path != legacySupport.standardizedFileURL.path else { return }

        let marker = newSupport.appendingPathComponent(markerName)
        guard !fm.fileExists(atPath: marker.path) else { return }
        try? fm.createDirectory(at: newSupport, withIntermediateDirectories: true)

        // 1. The index (and any older backups beside it).
        let legacyIndex = legacySupport.appendingPathComponent("VaultIndex.json")
        let newIndex = newSupport.appendingPathComponent("VaultIndex.json")
        var copiedIndex = false
        if fm.fileExists(atPath: legacyIndex.path) {
            do {
                let data = try Data(contentsOf: legacyIndex)
                // Something already in the container (an earlier failed attempt
                // started empty and saved): keep it aside rather than lose it.
                if fm.fileExists(atPath: newIndex.path) {
                    let aside = newSupport.appendingPathComponent(
                        "VaultIndex.before-migration-\(Int(Date().timeIntervalSince1970)).json")
                    try? fm.moveItem(at: newIndex, to: aside)
                }
                try data.write(to: newIndex, options: .atomic)
                try data.write(to: newSupport.appendingPathComponent(backupName), options: .atomic)
                copiedIndex = true
                let others = (try? fm.contentsOfDirectory(at: legacySupport, includingPropertiesForKeys: nil)) ?? []
                for file in others where file.lastPathComponent != "VaultIndex.json"
                    && file.pathExtension == "json" {
                    let dest = newSupport.appendingPathComponent(file.lastPathComponent)
                    if !fm.fileExists(atPath: dest.path) { try? fm.copyItem(at: file, to: dest) }
                }
            } catch {
                NSLog("The Vault: couldn't copy the library into the sandbox — \(error.localizedDescription)")
                problem = "The Vault couldn't open your existing library at \(legacyIndex.path) "
                    + "(\(error.localizedDescription)). It hasn't been changed. Quit and reopen The Vault to try again."
                return                                   // no marker: retry next launch
            }
        }

        // 2. Settings: copy anything not already set in the container.
        var copiedPrefs = 0
        if let data = try? Data(contentsOf: legacyPrefs),
           let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
            let defaults = UserDefaults.standard
            for (key, value) in dict where defaults.object(forKey: key) == nil {
                defaults.set(value, forKey: key)
                copiedPrefs += 1
            }
        }

        // 3. Record it, so this never runs again and overwrites newer work.
        let note: [String: Any] = [
            "migratedAt": ISO8601DateFormatter().string(from: Date()),
            "from": legacySupport.path,
            "copiedIndex": copiedIndex,
            "copiedSettings": copiedPrefs,
            "note": "Copied on the first sandboxed launch. The originals were left in place as a backup."
        ]
        if let json = try? JSONSerialization.data(withJSONObject: note, options: [.prettyPrinted, .sortedKeys]) {
            try? json.write(to: marker, options: .atomic)
        }
        NSLog("The Vault: migrated library into the sandbox (index: \(copiedIndex), settings: \(copiedPrefs))")

        // 4. Saved frames, so clips on unplugged drives still show a picture.
        //    Regenerable, so this runs in the background and skips what exists.
        DispatchQueue.global(qos: .utility).async {
            let fm = FileManager.default
            guard let files = try? fm.contentsOfDirectory(at: legacyThumbs, includingPropertiesForKeys: nil)
            else { return }
            try? fm.createDirectory(at: newThumbs, withIntermediateDirectories: true)
            var n = 0
            for file in files where file.pathExtension == "jpg" {
                let dest = newThumbs.appendingPathComponent(file.lastPathComponent)
                if !fm.fileExists(atPath: dest.path), (try? fm.copyItem(at: file, to: dest)) != nil { n += 1 }
            }
            NSLog("The Vault: copied \(n) saved thumbnails into the sandbox")
        }
    }
}
