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
        guard let flag = args.firstIndex(of: "--slate-debug"), flag + 1 < args.count else { return }
        let out = URL(fileURLWithPath: args[flag + 1])
        let files = Array(args[(flag + 2)...])

        var report = ""
        func line(_ s: String) {
            report += s + "\n"
            try? report.write(to: out, atomically: true, encoding: .utf8)   // progress survives a crash
        }

        if SFSpeechRecognizer.authorizationStatus() == .notDetermined {
            let wait = DispatchSemaphore(value: 0)
            SFSpeechRecognizer.requestAuthorization { _ in wait.signal() }
            _ = wait.wait(timeout: .now() + 120)
        }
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
}
#endif
