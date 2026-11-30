//
//  SlateDetector.swift
//  The Vault
//
//  On-device scene/take detection for one clip. Free, private, and read-only.
//
//  Everything is anchored on the CLAP — the sharp transient when the sticks
//  close. The callout ("Two delta, take one… marker") comes just before it and
//  the slate is held steadiest just before it, wherever that falls in the clip
//  (camera pre-roll can push it 15 s in).
//
//   • Audio — mix every audio track to 16 kHz mono, find the clap, then run
//     Apple speech recognition (on-device only; never a server) on:
//       1. the callout window just before the clap, high-passed and gain-raised
//          so a quiet 2nd AC on a camera scratch track is still heard;
//       2. then each separate spoken phrase in the first 20 s, one request per
//          phrase, until a full scene + take is found.
//     Phrase-at-a-time matters: after a pause the recognizer starts a new
//     transcription and its final result keeps only the last phrase, which is
//     how a callout followed by "…Action" used to come back as just "Action".
//   • Picture — Vision text recognition on frames just before the clap plus
//     the first few seconds.
//   • Tail slate — if the head has nothing, repeat on the end of the clip
//     (OCR upright and upside-down, since tail slates are held upside down).
//
//  Text parsing and the picture/audio merge live in SlateParsing.swift.
//  Synchronous per clip; SlateService runs it on a background queue.
//

import Foundation
import AVFoundation
import Vision
import Speech
import ImageIO

enum SlateDetector {

    private enum T {
        static let ocrMaxPixel: CGFloat = 1600
        static let headTimes: [Double] = [0.3, 1.0, 1.8, 2.6]
        static let preClapOffsets: [Double] = [0.15, 0.5, 1.0]   // OCR frames before the clap
        static let tailOffsets: [Double] = [2.6, 1.8, 1.0, 0.3]   // seconds before the end
        static let audioWindow = 20.0                            // seconds scanned for the callout
        static let calloutBeforeClap = 6.0
        static let calloutAfterClap = 1.5                        // "…marker" lands after the clap
        static let sampleRate = 16_000.0
        static let maxPhrases = 8
        static let speechTimeout: DispatchTimeInterval = .seconds(15)
        static let transcriptLimit = 400
    }

    /// Optional diagnostics sink (used by the debug runner; nil in normal use).
    static var trace: ((String) -> Void)?
    private static func log(_ s: @autoclosure () -> String) { trace?(s()) }

    /// Detect the scene/take for a video clip. Returns nil for photos or when
    /// the file can't be read (e.g. drive unmounted).
    static func detect(_ item: MediaItem) -> SlateInfo? {
        guard item.kind == .video, item.isReadable else { return nil }
        let asset = AVURLAsset(url: item.url)
        let duration = item.duration ?? CMTimeGetSeconds(asset.duration)
        guard duration.isFinite, duration > 0 else { return nil }
        let speech = SpeechContext.make()

        // Head of the clip.
        let head = readWindow(asset: asset, start: 0, seconds: min(T.audioWindow, duration),
                              duration: duration, speech: speech, orientations: [.up])
        var best = head
        var tailSlate = false

        // Nothing at the head → look for a backslate at the tail.
        if !head.foundAnything, duration > 4 {
            let start = max(T.audioWindow, duration - T.audioWindow)   // don't re-read the head
            if duration - start > 1 {
                let tail = readWindow(asset: asset, start: start, seconds: duration - start,
                                      duration: duration, speech: speech, orientations: [.up, .down],
                                      tailFrames: true)
                if tail.foundAnything || tail.saidTail {
                    best = tail
                    tailSlate = true
                }
            }
        }

        var info = SlateCombiner.combine(visual: best.visual,
                                         audio: best.audio,
                                         slateSeen: best.slateSeen,
                                         tailSlate: tailSlate,
                                         transcript: best.transcript.map { String($0.prefix(T.transcriptLimit)) },
                                         speechUnavailable: speech == nil && head.hadAudio,
                                         roomTone: best.roomTone,
                                         fingerprint: item.analysisFingerprint)
        info.clapTime = best.clapTime
        info.detectorVersion = SlateInfo.currentDetectorVersion
        return info
    }

    // MARK: - One window (head or tail)

    private struct WindowResult {
        var visual: SlateReading
        var slateSeen: Bool
        var pictureRoomTone: Bool
        var audio: SlateReading?
        var transcript: String?
        var clapTime: Double?
        var hadAudio: Bool
        var saidTail: Bool

        var roomTone: Bool { pictureRoomTone || (transcript.map(SpokenSlateParser.mentionsRoomTone) ?? false) }
        var foundAnything: Bool { !visual.isEmpty || slateSeen || audio?.scene != nil || roomTone }
    }

    private static func readWindow(asset: AVURLAsset, start: Double, seconds: Double, duration: Double,
                                   speech: SpeechContext?, orientations: [CGImagePropertyOrientation],
                                   tailFrames: Bool = false) -> WindowResult {
        // Audio first: the clap tells the picture pass where to look.
        let samples = readMono(asset: asset, start: start, seconds: seconds)
        let clapLocal = samples.flatMap { AudioSignal.clapTime($0, sampleRate: T.sampleRate) }
        let clap = clapLocal.map { start + $0 }
        log(String(format: "  window %.1f–%.1fs audio=%@ clap=%@", start, start + seconds,
                   samples == nil ? "none" : "yes", clap.map { String(format: "%.2fs", $0) } ?? "none"))

        // Picture.
        var times: [Double] = tailFrames
            ? T.tailOffsets.map { duration - $0 }
            : T.headTimes.map { min($0, max(0, duration - 0.05)) }
        if let clap { times = T.preClapOffsets.map { max(0, clap - $0) } + times }
        let picture = readPicture(asset: asset, times: uniqueTimes(times.filter { $0 >= 0 && $0 < duration }),
                                  orientations: orientations)
        log("  picture: \(picture.reading.label) seen=\(picture.slateSeen) roomTone=\(picture.roomTone)")

        // Audio → text.
        var transcript: String?
        var reading: SlateReading?
        if let samples, let speech {
            let heard = transcribeCallout(samples, clapLocal: clapLocal, speech: speech)
            transcript = heard.text.isEmpty ? nil : heard.text
            reading = heard.reading
            log("  heard: \"\(heard.text)\" → \(heard.reading.label)")
        }
        return WindowResult(visual: picture.reading, slateSeen: picture.slateSeen,
                            pictureRoomTone: picture.roomTone,
                            audio: reading, transcript: transcript, clapTime: clap,
                            hadAudio: samples != nil,
                            saidTail: transcript.map(SpokenSlateParser.mentionsTailSlate) ?? false)
    }

    private static func uniqueTimes(_ times: [Double]) -> [Double] {
        var out: [Double] = []
        for t in times where !out.contains(where: { abs($0 - t) < 0.12 }) { out.append(t) }
        return out
    }

    // MARK: - Picture

    private static func readPicture(asset: AVURLAsset, times: [Double],
                                    orientations: [CGImagePropertyOrientation])
        -> (reading: SlateReading, slateSeen: Bool, roomTone: Bool) {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: T.ocrMaxPixel, height: T.ocrMaxPixel)
        // Tight tolerance so the sampled times don't all snap to one keyframe.
        let tolerance = CMTime(seconds: 0.1, preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance

        var readings: [SlateReading] = []
        var seen = false
        var roomTone = false
        for t in times {
            let time = CMTime(seconds: max(0, t), preferredTimescale: 600)
            guard let frame = try? generator.copyCGImage(at: time, actualTime: nil) else { continue }
            for orientation in orientations {
                let result = OCRSlateParser.parse(recognizeText(in: frame, orientation: orientation))
                if result.slateSeen { seen = true }
                if result.roomTone { roomTone = true }
                if !result.reading.isEmpty { readings.append(result.reading) }
            }
        }
        return (OCRSlateParser.vote(readings), seen, roomTone)
    }

    private static func recognizeText(in image: CGImage,
                                      orientation: CGImagePropertyOrientation) -> [OCRTextBox] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["en-US"]
        // Slate values are short codes ("12A", "4"); spell-correction would
        // "fix" them into words.
        request.usesLanguageCorrection = false
        request.minimumTextHeight = 0.02
        let handler = VNImageRequestHandler(cgImage: image, orientation: orientation, options: [:])
        do { try handler.perform([request]) } catch { return [] }
        return (request.results ?? []).compactMap { obs in
            guard let text = obs.topCandidates(1).first?.string else { return nil }
            let b = obs.boundingBox
            return OCRTextBox(text: text, x: Double(b.minX), y: Double(b.minY),
                              width: Double(b.width), height: Double(b.height))
        }
    }

    // MARK: - Audio → text (on-device speech only)

    /// What can turn audio into text on this Mac: Whisper once its model is
    /// downloaded (Settings ▸ Analysis), else macOS's on-device recognizer.
    /// Nil when neither is available.
    struct SpeechContext {
        let whisper: WhisperEngine?
        let recognizer: SFSpeechRecognizer?

        static func make() -> SpeechContext? {
            let whisper = WhisperEngine.shared
            var apple: SFSpeechRecognizer?
            if whisper == nil, SFSpeechRecognizer.authorizationStatus() == .authorized,
               let r = SFSpeechRecognizer(locale: Locale(identifier: "en-US")), r.supportsOnDeviceRecognition {
                // Callbacks arrive here, never main — we block a background
                // thread while waiting for each result.
                let q = OperationQueue()
                q.maxConcurrentOperationCount = 1
                r.queue = q
                apple = r
            }
            guard whisper != nil || apple != nil else { return nil }
            return SpeechContext(whisper: whisper, recognizer: apple)
        }
    }

    /// Whether speech can run locally right now.
    static var onDeviceSpeechReady: Bool { SpeechContext.make() != nil }

    /// Transcribe the callout: the window around the clap first, then each
    /// separate phrase in the window, stopping once a full scene + take parses.
    ///
    /// Speech in the callout window (just before the clap, or the opening
    /// seconds when there's no clap) is read *relaxed* — sound-alikes like
    /// "seem to see one" count — because nearly everything said there is slate
    /// talk. Everything else is read strictly, so dialogue can't pose as a slate.
    private static func transcribeCallout(_ samples: [Float], clapLocal: Double?,
                                          speech: SpeechContext) -> (text: String, reading: SlateReading) {
        let sr = T.sampleRate
        var callout: [String] = []      // relaxed
        var other: [String] = []        // strict
        var covered: [(Double, Double)] = []

        func best() -> SlateReading {
            let relaxed = SpokenSlateParser.parse(callout.joined(separator: " "), relaxed: true)
            let strict = SpokenSlateParser.parse((callout + other).joined(separator: " "))
            func score(_ r: SlateReading) -> Int { (r.scene != nil ? 2 : 0) + (r.take != nil ? 1 : 0) }
            return score(strict) > score(relaxed) ? strict : relaxed
        }

        if let clap = clapLocal {
            let a = max(0, clap - T.calloutBeforeClap)
            let b = min(Double(samples.count) / sr, clap + T.calloutAfterClap)
            let text = recognize(Array(samples[Int(a * sr)..<Int(b * sr)]), speech: speech)
            log(String(format: "    callout %.1f–%.1fs: \"%@\"", a, b, text))
            if !text.isEmpty { callout.append(text) }
            covered.append((a, b))
        }

        if !best().isComplete {
            var phrases = AudioSignal.speechSegments(samples, sampleRate: sr)
                .filter { seg in !covered.contains { seg.start >= $0.0 && seg.end <= $0.1 } }
            if phrases.isEmpty, clapLocal == nil {
                // No clear phrases (very quiet track) — fall back to fixed windows.
                let total = Double(samples.count) / sr
                phrases = stride(from: 0.0, to: min(total, 15), by: 5).map { ($0, min(total, $0 + 5)) }
            }
            for seg in phrases.prefix(T.maxPhrases) {
                let text = recognize(Array(samples[Int(seg.start * sr)..<Int(seg.end * sr)]), speech: speech)
                log(String(format: "    phrase %.1f–%.1fs: \"%@\"", seg.start, seg.end, text))
                if !text.isEmpty {
                    // Without a clap, the opening seconds are the likely callout.
                    if clapLocal == nil && seg.start < T.calloutBeforeClap { callout.append(text) }
                    else { other.append(text) }
                }
                if best().isComplete { break }
            }
        }
        return ((callout + other).joined(separator: " "), best())
    }

    /// Recognize one short stretch of audio. Partial results are kept across
    /// the recognizer's post-pause resets so no phrase is dropped.
    static func recognize(_ raw: [Float], speech: SpeechContext, contextualStrings: [String]? = nil) -> String {
        guard raw.count > Int(T.sampleRate * 0.25) else { return "" }
        if let whisper = speech.whisper {
            return whisper.transcribe(AudioSignal.prepareForSpeech(raw), hints: contextualStrings ?? [])
        }
        guard let recognizer = speech.recognizer,
              let buffer = pcmBuffer(AudioSignal.prepareForSpeech(raw))
        else { return "" }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true      // never send audio off the Mac
        request.shouldReportPartialResults = true
        request.contextualStrings = contextualStrings ?? ["scene", "take", "marker", "mark it", "tail slate", "room tone",
                                    "alpha", "bravo", "charlie", "delta", "echo", "foxtrot",
                                    "golf", "hotel", "juliet", "kilo", "lima", "mike",
                                    "november", "papa", "romeo", "sierra", "tango", "victor"]

        let finished = DispatchSemaphore(value: 0)
        let lock = NSLock()
        var committed: [String] = []
        var current = ""
        var isDone = false

        let task = recognizer.recognitionTask(with: request) { result, error in
            lock.lock(); defer { lock.unlock() }
            guard !isDone else { return }
            if let result {
                let text = result.bestTranscription.formattedString
                if Self.isReset(from: current, to: text) { committed.append(current) }
                if !text.isEmpty { current = text }
                if result.isFinal { isDone = true; finished.signal() }
            } else if error != nil {
                isDone = true; finished.signal()        // e.g. "no speech detected"
            }
        }
        request.append(buffer)
        request.endAudio()
        if finished.wait(timeout: .now() + T.speechTimeout) == .timedOut { task.cancel() }

        lock.lock(); defer { lock.unlock() }
        return (committed + [current]).filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// The recognizer restarted (new phrase) rather than revising the current one.
    private static func isReset(from old: String, to new: String) -> Bool {
        let o = old.lowercased().split(separator: " ")
        let n = new.lowercased().split(separator: " ")
        guard !o.isEmpty, !n.isEmpty else { return false }
        return n.count < o.count && n.first != o.first
    }

    private static func pcmBuffer(_ samples: [Float]) -> AVAudioPCMBuffer? {
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: T.sampleRate,
                                         channels: 1, interleaved: false),
              let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = pcm.floatChannelData?[0] else { return nil }
        samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: samples.count) }
        pcm.frameLength = AVAudioFrameCount(samples.count)
        return pcm
    }

    /// Decode a window of ALL audio tracks, mixed to 16 kHz mono floats.
    static func readMono(asset: AVURLAsset, start: Double, seconds: Double) -> [Float]? {
        let tracks = asset.tracks(withMediaType: .audio)
        guard !tracks.isEmpty, seconds > 0, let reader = try? AVAssetReader(asset: asset) else { return nil }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
            AVNumberOfChannelsKey: 1,
            AVSampleRateKey: T.sampleRate
        ]
        let output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: settings)
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        reader.timeRange = CMTimeRange(start: CMTime(seconds: max(0, start), preferredTimescale: 600),
                                       duration: CMTime(seconds: seconds, preferredTimescale: 600))
        guard reader.startReading() else { return nil }

        var samples: [Float] = []
        samples.reserveCapacity(Int(T.sampleRate * seconds))
        while let sample = output.copyNextSampleBuffer() {
            defer { CMSampleBufferInvalidate(sample) }
            guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            let count = CMBlockBufferGetDataLength(block) / MemoryLayout<Float>.size
            guard count > 0 else { continue }
            let start = samples.count
            samples.append(contentsOf: repeatElement(0, count: count))
            // Copy handles non-contiguous block buffers safely.
            let status = samples.withUnsafeMutableBufferPointer { buf in
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: count * MemoryLayout<Float>.size,
                                           destination: buf.baseAddress! + start)
            }
            if status != kCMBlockBufferNoErr { samples.removeLast(count) }
        }
        reader.cancelReading()
        return samples.count > Int(T.sampleRate * 0.25) ? samples : nil
    }
}
