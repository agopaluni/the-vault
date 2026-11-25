//
//  FootageReader.swift
//  The Vault
//
//  Reads what a take actually contains, on this Mac: the dialogue (on-device
//  speech recognition — audio never leaves the Mac) and how it's framed (face
//  size and count from a few frames). The script aligner uses this to work out
//  which lines each setup covers, whatever the slate or shot list says.
//

import Foundation
import AVFoundation
import Vision

enum FootageReader {
    static let sampleRate = 16_000.0
    /// Enough for a long dialogue take; the rest of a runaway roll adds nothing.
    static let maxSeconds = 300.0
    /// Speech requests stay short so on-device recognition stays fast and reliable.
    static let maxChunk = 20.0

    /// Read one take. `names` (the script's characters) help recognition.
    static func read(_ item: MediaItem, names: [String]) -> FootageReading? {
        guard item.kind == .video, FileManager.default.fileExists(atPath: item.path) else { return nil }
        let asset = AVURLAsset(url: item.url)
        let duration = item.duration ?? asset.duration.seconds
        guard duration.isFinite, duration > 0 else { return nil }

        let framing = readFraming(asset: asset, duration: duration)
        guard let speech = SlateDetector.SpeechContext.make() else {
            return FootageReading(segments: [], faceHeight: framing.height, faceCount: framing.count, speechUnavailable: true)
        }
        var segments: [FootageReading.Segment] = []
        if let samples = SlateDetector.readMono(asset: asset, start: 0, seconds: min(duration, maxSeconds)) {
            let context = names.map { $0.capitalized } + ["cut", "action"]
            for chunk in chunks(AudioSignal.speechSegments(samples, sampleRate: sampleRate)) {
                let a = Int(chunk.start * sampleRate), b = min(samples.count, Int(chunk.end * sampleRate))
                guard b > a else { continue }
                let text = SlateDetector.recognize(Array(samples[a..<b]), speech: speech, contextualStrings: context)
                if !text.isEmpty { segments.append(.init(start: chunk.start, end: chunk.end, text: text)) }
            }
        }
        return FootageReading(segments: segments, faceHeight: framing.height, faceCount: framing.count)
    }

    /// Join neighbouring phrases into requests of up to `maxChunk` seconds.
    static func chunks(_ phrases: [(start: Double, end: Double)]) -> [(start: Double, end: Double)] {
        var out: [(start: Double, end: Double)] = []
        for p in phrases {
            if let last = out.last, p.start - last.end < 1.5, p.end - last.start <= maxChunk {
                out[out.count - 1].end = p.end
            } else {
                out.append(p)
            }
        }
        return out
    }

    /// Face size and count over three frames past the slate.
    static func readFraming(asset: AVURLAsset, duration: Double) -> (height: Double?, count: Int) {
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 640, height: 640)
        gen.requestedTimeToleranceBefore = CMTime(seconds: 0.5, preferredTimescale: 600)
        gen.requestedTimeToleranceAfter = CMTime(seconds: 0.5, preferredTimescale: 600)
        var heights: [Double] = []
        var maxCount = 0
        for f in [0.35, 0.55, 0.75] {
            let t = CMTime(seconds: duration * f, preferredTimescale: 600)
            guard let image = try? gen.copyCGImage(at: t, actualTime: nil) else { continue }
            let request = VNDetectFaceRectanglesRequest()
            try? VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
            // Ignore tiny faces (posters, background extras).
            let faces = (request.results ?? []).filter { $0.boundingBox.height > 0.03 }
            maxCount = max(maxCount, faces.count)
            heights.append(faces.map { Double($0.boundingBox.height) }.max() ?? 0)
        }
        let withFaces = heights.filter { $0 > 0 }.sorted()
        guard !withFaces.isEmpty else { return (nil, 0) }
        return (withFaces[withFaces.count / 2], maxCount)
    }
}
