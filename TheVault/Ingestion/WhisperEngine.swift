//
//  WhisperEngine.swift
//  The Vault
//
//  On-device speech recognition with Whisper (whisper.cpp, built into the
//  app). Used for slate callouts ("scene one bravo, take three") and the
//  dialogue the script matcher listens to. Nothing leaves the Mac: the only
//  network use is the one-time model download from the whisper.cpp project on
//  Hugging Face, checked against its published SHA-1 before it's used.
//
//  Whisper only ever hears stretches the speech detector found, never
//  silence, so it doesn't invent words. Until a model is downloaded the app
//  keeps using macOS's built-in recognizer.
//

import Foundation
import CryptoKit
import Whisper

final class WhisperEngine: @unchecked Sendable {

    // MARK: Models

    enum Model: String, CaseIterable, Identifiable {
        case baseEn = "base.en", smallEn = "small.en"
        var id: String { rawValue }
        var fileName: String { "ggml-\(rawValue).bin" }
        var url: URL { URL(string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/\(fileName)")! }
        /// Published in whisper.cpp's models/README.md.
        var sha1: String {
            switch self {
            case .baseEn: return "137c40403d78fd54d454da0f9bd998f78703390c"
            case .smallEn: return "db8a495a91d927739e50b3fc1cc4c6b8f6c2d022"
            }
        }
        var title: String {
            switch self {
            case .baseEn: return "Base (English) · 142 MB · fast"
            case .smallEn: return "Small (English) · 466 MB · more accurate, ~3× slower"
            }
        }
    }

    static let modelKey = "whisper.model"
    static var selectedModel: Model {
        get { Model(rawValue: UserDefaults.standard.string(forKey: modelKey) ?? "") ?? .baseEn }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: modelKey) }
    }

    static var modelsDirectory: URL {
        // For the slate test harness; the sandboxed app can't read elsewhere anyway.
        if let dir = ProcessInfo.processInfo.environment["VAULT_WHISPER_DIR"] { return URL(fileURLWithPath: dir) }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("The Vault/Models", isDirectory: true)
    }
    static func path(for model: Model) -> URL { modelsDirectory.appendingPathComponent(model.fileName) }
    static func isDownloaded(_ model: Model) -> Bool { FileManager.default.fileExists(atPath: path(for: model).path) }

    // MARK: Shared engine

    private static let lock = NSLock()
    private static var loaded: (model: Model, engine: WhisperEngine)?

    /// The engine for the selected model, loading it on first use; nil until downloaded.
    static var shared: WhisperEngine? {
        lock.lock(); defer { lock.unlock() }
        let model = selectedModel
        if let loaded, loaded.model == model { return loaded.engine }
        guard isDownloaded(model), let engine = WhisperEngine(path: path(for: model)) else { return nil }
        loaded = (model, engine)
        return engine
    }

    /// Forget the loaded model (after switching or deleting).
    static func unload() { lock.lock(); loaded = nil; lock.unlock() }

    // MARK: Instance

    private let ctx: OpaquePointer
    private let callLock = NSLock()      // one decode at a time per context

    private init?(path: URL) {
        var params = whisper_context_default_params()
        params.use_gpu = true             // Metal on Apple silicon; CPU elsewhere
        guard let ctx = whisper_init_from_file_with_params(path.path, params) else { return nil }
        self.ctx = ctx
    }

    deinit { whisper_free(ctx) }

    /// Transcribe 16 kHz mono float samples. `hints` bias spelling toward words
    /// the shoot uses (character names, "scene", "take", the phonetic alphabet).
    func transcribe(_ samples: [Float], hints: [String] = []) -> String {
        guard samples.count > 16_000 / 4 else { return "" }
        callLock.lock(); defer { callLock.unlock() }

        var params = whisper_full_default_params(WHISPER_SAMPLING_GREEDY)
        params.print_progress = false
        params.print_realtime = false
        params.print_timestamps = false
        params.print_special = false
        params.translate = false
        params.no_context = true
        params.no_timestamps = true
        params.single_segment = false
        params.suppress_blank = true
        params.n_threads = Int32(max(1, min(8, ProcessInfo.processInfo.activeProcessorCount - 1)))

        // A slate callout reads like this; priming with the format helps
        // Whisper write "Scene 1B, take 2" rather than "seen one be take to".
        var prompt = "Scene 1B, take 2. Scene 4C, take 3. Mark it. Room tone."
        let extra = hints.filter { $0.count > 1 }.prefix(40).joined(separator: ", ")
        if !extra.isEmpty { prompt += " " + extra + "." }

        let result: Int32 = "en".withCString { lang in
            prompt.withCString { cPrompt in
                params.language = lang
                params.initial_prompt = cPrompt
                return samples.withUnsafeBufferPointer { buf in
                    whisper_full(ctx, params, buf.baseAddress, Int32(buf.count))
                }
            }
        }
        guard result == 0 else { return "" }
        var text = ""
        for i in 0..<whisper_full_n_segments(ctx) {
            if let seg = whisper_full_get_segment_text(ctx, i) { text += String(cString: seg) }
        }
        return Self.clean(text)
    }

    /// Drop Whisper's non-speech tags ("[BLANK_AUDIO]", "(wind blowing)").
    static func clean(_ text: String) -> String {
        text.replacingOccurrences(of: #"\[[^\]]*\]|\([^)]*\)"#, with: " ", options: .regularExpression)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    // MARK: Download

    enum DownloadError: LocalizedError {
        case checksum, http(Int)
        var errorDescription: String? {
            switch self {
            case .checksum: return "The downloaded model didn't match its published checksum, so it wasn't used. Try again."
            case .http(let code): return "The model download failed (HTTP \(code)). Check your connection and try again."
            }
        }
    }

    /// Download and verify a model, reporting progress 0…1 on the main queue.
    static func download(_ model: Model, progress: @escaping @Sendable (Double) -> Void) async throws {
        let delegate = ProgressDelegate(progress)
        let session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (temp, response) = try await session.download(from: model.url)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 { throw DownloadError.http(http.statusCode) }
        guard try sha1(of: temp) == model.sha1 else {
            try? FileManager.default.removeItem(at: temp)
            throw DownloadError.checksum
        }
        try FileManager.default.createDirectory(at: modelsDirectory, withIntermediateDirectories: true)
        let dest = path(for: model)
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.moveItem(at: temp, to: dest)
        unload()
    }

    static func delete(_ model: Model) {
        try? FileManager.default.removeItem(at: path(for: model))
        unload()
    }

    private static func sha1(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = Insecure.SHA1()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private final class ProgressDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
        let report: @Sendable (Double) -> Void
        init(_ report: @escaping @Sendable (Double) -> Void) { self.report = report }
        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64,
                        totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
            guard totalBytesExpectedToWrite > 0 else { return }
            let f = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
            DispatchQueue.main.async { self.report(f) }
        }
        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
    }
}

/// Download state of the selected Whisper model, for Settings and notices.
@MainActor
final class WhisperModelManager: ObservableObject {
    static let shared = WhisperModelManager()

    enum State: Equatable { case missing, downloading(Double), ready, failed(String) }
    @Published private(set) var state: State = .missing
    @Published var model: WhisperEngine.Model {
        didSet { WhisperEngine.selectedModel = model; WhisperEngine.unload(); refresh() }
    }

    private var task: Task<Void, Never>?

    private init() {
        model = WhisperEngine.selectedModel
        refresh()
    }

    var isReady: Bool { state == .ready }

    func refresh() {
        if case .downloading = state { return }
        state = WhisperEngine.isDownloaded(model) ? .ready : .missing
    }

    /// Start downloading the selected model if it isn't here yet. Returns true
    /// when it's already available.
    @discardableResult
    func ensureDownloaded() -> Bool {
        refresh()
        if state == .ready { return true }
        if case .downloading = state { return false }
        download()
        return false
    }

    func download() {
        let model = self.model
        state = .downloading(0)
        task = Task { [weak self] in
            do {
                try await WhisperEngine.download(model) { f in
                    Task { @MainActor in
                        if case .downloading = self?.state { self?.state = .downloading(f) }
                    }
                }
                self?.state = .ready
            } catch {
                self?.state = .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            }
        }
    }

    func cancel() { task?.cancel(); task = nil; refresh() }

    func delete() { WhisperEngine.delete(model); refresh() }
}
