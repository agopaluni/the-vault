//
//  Timecode.swift
//  The Vault
//
//  Source timecode for NLE hand-off. Editors match clips by timecode, so an
//  exported bin or timeline has to carry each clip's real start TC.
//
//   • Sony XAVC (MP4): AVFoundation can't see Sony's timecode track, but the
//     camera writes the same XML into the file (a top-level `meta` box at the
//     end) and as a sidecar beside each clip (C2471M01.XML). Its
//     <LtcChange frameCount="0" value="08081603"/> is the start TC with its
//     pairs reversed (FFSSMMHH → 03:16:08:08). The sidecar sits next to the
//     clip or in the card's M4ROOT/CLIP folder; clips copied off the card on
//     their own still carry the embedded copy.
//   • QuickTime (MOV): a standard timecode ('tmcd') track.
//   • Otherwise unknown — the export says so rather than inventing one.
//

import Foundation
import AVFoundation

struct SourceTimecode: Equatable {
    enum Origin: String { case sonySidecar, quickTime }
    /// Frames since 00:00:00:00 at the nominal (rounded) rate, e.g. 24 for 23.976.
    var frames: Int
    var nominalFPS: Int
    var origin: Origin

    var string: String { Timecode.format(frames: frames, nominalFPS: nominalFPS) }
}

enum Timecode {

    // MARK: Pure helpers

    /// Sony LTC value "FFSSMMHH" (two decimal digits each) → (h, m, s, f).
    static func parseSonyValue(_ value: String) -> (h: Int, m: Int, s: Int, f: Int)? {
        let digits = value.filter(\.isNumber)
        guard digits.count == 8 else { return nil }
        let pairs = stride(from: 0, to: 8, by: 2).map { i -> Int in
            let a = digits.index(digits.startIndex, offsetBy: i)
            return Int(digits[a..<digits.index(a, offsetBy: 2)])!
        }
        let (f, s, m, h) = (pairs[0], pairs[1], pairs[2], pairs[3])
        guard h < 24, m < 60, s < 60, f < 120 else { return nil }
        return (h, m, s, f)
    }

    /// The `value` of the first `<LtcChange frameCount="0" …>` in a Sony sidecar.
    static func sonyStartValue(inSidecar xml: String) -> String? {
        guard let r = xml.range(of: #"<LtcChange[^>]*frameCount="0"[^>]*>"#, options: .regularExpression)
        else { return nil }
        let tag = String(xml[r])
        guard let v = tag.range(of: #"value="([0-9]{8})""#, options: .regularExpression) else { return nil }
        return String(tag[v].filter(\.isNumber))
    }

    static func nominalFPS(_ fps: Double) -> Int { max(1, Int(fps.rounded())) }

    static func format(frames: Int, nominalFPS fps: Int) -> String {
        let f = frames % fps, totalSeconds = frames / fps
        return String(format: "%02d:%02d:%02d:%02d", totalSeconds / 3600, (totalSeconds / 60) % 60, totalSeconds % 60, f)
    }

    // MARK: Reading

    /// Start timecode for a clip, or nil when none can be found.
    static func read(_ url: URL, fps: Double?) -> SourceTimecode? {
        let nominal = nominalFPS(fps ?? 24)
        let sidecarXML = sonySidecar(for: url).flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        if let xml = sidecarXML ?? sonyEmbeddedXML(url),
           let value = sonyStartValue(inSidecar: xml),
           let t = parseSonyValue(value) {
            let frames = ((t.h * 60 + t.m) * 60 + t.s) * nominal + t.f
            return SourceTimecode(frames: frames, nominalFPS: nominal, origin: .sonySidecar)
        }
        if let frames = quickTimeStartFrame(url) {
            return SourceTimecode(frames: frames, nominalFPS: nominal, origin: .quickTime)
        }
        return nil
    }

    /// C2471.MP4 → C2471M01.XML beside it, or in an ancestor's M4ROOT/CLIP.
    static func sonySidecar(for url: URL) -> URL? {
        let fm = FileManager.default
        let stem = url.deletingPathExtension().lastPathComponent
        let name = stem + "M01.XML"
        let beside = url.deletingLastPathComponent().appendingPathComponent(name)
        if fm.fileExists(atPath: beside.path) { return beside }
        var dir = url.deletingLastPathComponent()
        for _ in 0..<5 {
            let candidate = dir.appendingPathComponent("M4ROOT/CLIP").appendingPathComponent(name)
            if fm.fileExists(atPath: candidate.path) { return candidate }
            let parent = dir.deletingLastPathComponent()
            if parent.path == dir.path { break }
            dir = parent
        }
        return nil
    }

    /// The NonRealTimeMeta XML a Sony camera embeds in an MP4: the payload of
    /// a top-level `meta` (or `uuid`) box that mentions LtcChange.
    static func sonyEmbeddedXML(_ url: URL) -> String? {
        guard ["mp4", "m4v"].contains(url.pathExtension.lowercased()),
              let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        guard let size = try? h.seekToEnd() else { return nil }
        var pos: UInt64 = 0
        for _ in 0..<64 where pos + 8 <= size {
            try? h.seek(toOffset: pos)
            guard let head = try? h.read(upToCount: 16), head.count >= 8 else { return nil }
            var boxSize = UInt64(head[0..<4].reduce(UInt32(0)) { $0 << 8 | UInt32($1) })
            let type = String(decoding: head[4..<8], as: UTF8.self)
            if boxSize == 1, head.count >= 16 {
                boxSize = head[8..<16].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
            } else if boxSize == 0 {
                boxSize = size - pos
            }
            guard boxSize >= 8 else { return nil }
            if type == "meta" || type == "uuid", boxSize <= 4_000_000,
               let data = try? h.read(upToCount: Int(boxSize)) {
                let text = String(decoding: data, as: UTF8.self)
                if text.contains("LtcChange") { return text }
            }
            pos += boxSize
        }
        return nil
    }

    /// First frame number of a QuickTime timecode track.
    private static func quickTimeStartFrame(_ url: URL) -> Int? {
        let asset = AVURLAsset(url: url)
        guard let track = asset.tracks(withMediaType: .timecode).first,
              let reader = try? AVAssetReader(asset: asset) else { return nil }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        guard reader.startReading(), let sample = output.copyNextSampleBuffer(),
              let block = CMSampleBufferGetDataBuffer(sample) else { return nil }
        defer { reader.cancelReading() }
        var raw: UInt32 = 0
        guard CMBlockBufferGetDataLength(block) >= 4,
              CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: 4, destination: &raw) == kCMBlockBufferNoErr
        else { return nil }
        return Int(UInt32(bigEndian: raw))
    }
}
