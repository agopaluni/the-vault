//
//  BugReport.swift
//  The Vault
//
//  Help ▸ Report a Bug… opens a pre-filled email to the developer in the
//  user's mail app. It carries only what helps reproduce a problem — app
//  version, macOS version, Mac model, and library size — never file names,
//  folder paths, footage, transcripts or the API key. The user sees and edits
//  the whole message before anything is sent.
//

import AppKit

@MainActor
enum BugReport {
    static let address = "atharv@dusklightmedia.com"

    /// Open a new email in the user's mail app, or fall back to copying it.
    static func compose(store: LibraryStore?) {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? "?"
        let subject = "The Vault \(version) — bug report"
        let body = """
        What happened?


        What did you expect instead?


        Steps to get there (if you can):
        1.
        2.

        (Screenshots help: attach them to this email.)

        — — —
        The Vault \(version) (\(build))\(SourceAccess.isSandboxed ? ", sandboxed" : "")
        macOS \(ProcessInfo.processInfo.operatingSystemVersionString)
        Mac: \(macModel()), \(ProcessInfo.processInfo.processorCount) cores, \(ByteCountFormatter.string(fromByteCount: Int64(ProcessInfo.processInfo.physicalMemory), countStyle: .memory))
        Library: \(libraryLine(store))
        (No file names, folder paths or footage are included.)
        """

        var parts = URLComponents()
        parts.scheme = "mailto"
        parts.path = address
        parts.queryItems = [URLQueryItem(name: "subject", value: subject),
                            URLQueryItem(name: "body", value: body)]
        if let url = parts.url, NSWorkspace.shared.open(url) { return }

        // No mail app set up: copy everything and say where to send it.
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString("To: \(address)\nSubject: \(subject)\n\n\(body)", forType: .string)
        let alert = NSAlert()
        alert.messageText = "Couldn't open your mail app."
        alert.informativeText = "The report is copied to your clipboard. Paste it into an email to \(address)."
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    private static func libraryLine(_ store: LibraryStore?) -> String {
        guard let store else { return "—" }
        let offline = store.sources.filter { !$0.isAvailable }.count
        return "\(store.projects.count) projects, \(store.sources.count) sources (\(offline) unavailable), \(store.items.count) clips"
    }

    private static func macModel() -> String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        guard size > 0 else { return "Mac" }
        var buffer = [CChar](repeating: 0, count: size)
        sysctlbyname("hw.model", &buffer, &size, nil, 0)
        return String(cString: buffer)
    }
}
