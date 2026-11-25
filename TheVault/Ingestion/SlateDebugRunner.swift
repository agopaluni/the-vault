//
//  SlateDebugRunner.swift
//  The Vault
//
//  DEBUG BUILDS ONLY. Lets a developer run the real slate detector — with the
//  app's own Speech Recognition permission — over files from the command line
//  and get a text report, without touching the library:
//
//    open -n "The Vault.app" --args --slate-debug /path/report.txt a.mov b.mov …
//
//  The app runs the files, writes the report, and quits before any window,
//  store, or index is created.
//

#if DEBUG
import Foundation
import AVFoundation
import Speech

enum SlateDebugRunner {
    static func runIfRequested() {
        let args = CommandLine.arguments
        if let flag = args.firstIndex(of: "--footage-debug"), flag + 1 < args.count {
            runFootage(out: URL(fileURLWithPath: args[flag + 1]), files: Array(args[(flag + 2)...]))
        }
        guard let flag = args.firstIndex(of: "--slate-debug"), flag + 1 < args.count else { return }
        let out = URL(fileURLWithPath: args[flag + 1])
        let files = Array(args[(flag + 2)...])

        var report = ""
        func line(_ s: String) {
            report += s + "\n"
            try? report.write(to: out, atomically: true, encoding: .utf8)   // progress survives a crash
        }

        askForSpeech()
        line("speech auth=\(SFSpeechRecognizer.authorizationStatus().rawValue) "
             + "(3 = authorized) onDevice=\(SlateDetector.onDeviceSpeechReady)")

        SlateDetector.trace = { line($0) }
        for path in files {
            let asset = AVURLAsset(url: URL(fileURLWithPath: path))
            let item = MediaItem(sourceID: UUID(), path: path,
                                 filename: (path as NSString).lastPathComponent, kind: .video,
                                 fileSize: 1, duration: CMTimeGetSeconds(asset.duration))
            line("== \(item.filename)")
            let start = Date()
            if let s = SlateDetector.detect(item) {
                line(String(format: "RESULT %@ status=%@ conf=%.2f evidence=%@ note=%@ (%.1fs)",
                            s.sceneTake?.label ?? "—", s.status.rawValue, s.confidence,
                            s.evidence.map(\.rawValue).sorted().joined(separator: "+"),
                            s.reviewNote ?? "", Date().timeIntervalSince(start)))
            } else {
                line("RESULT nil")
            }
        }
        line("DONE")
        exit(0)
    }

    /// Ask for Speech Recognition while letting the main run loop turn, so the
    /// system prompt can actually appear (blocking main hid it).
    private static func askForSpeech() {
        guard SFSpeechRecognizer.authorizationStatus() == .notDetermined else { return }
        var answered = false
        SFSpeechRecognizer.requestAuthorization { _ in answered = true }
        let deadline = Date().addingTimeInterval(120)
        while !answered && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.2)) }
    }

    /// `--footage-debug out.json files…`: FootageReader on each file, as JSON
    /// keyed by filename (for testing the script aligner against real takes).
    private static func runFootage(out: URL, files: [String]) {
        askForSpeech()
        var results: [String: FootageReading] = [:]
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        for path in files {
            let asset = AVURLAsset(url: URL(fileURLWithPath: path))
            let item = MediaItem(sourceID: UUID(), path: path,
                                 filename: (path as NSString).lastPathComponent, kind: .video,
                                 fileSize: 1, duration: CMTimeGetSeconds(asset.duration))
            if let r = FootageReader.read(item, names: ["Kat", "Jai", "Ajay"]) { results[item.filename] = r }
            try? enc.encode(results).write(to: out)          // progress survives a crash
        }
        exit(0)
    }
}
#endif
