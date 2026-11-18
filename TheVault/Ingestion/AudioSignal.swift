//
//  AudioSignal.swift
//  The Vault
//
//  Small, pure DSP helpers for slate reading (no AVFoundation, so they can be
//  checked offline against real camera audio):
//
//   • clapTime        — the slate's clap: a near-instant jump far above the
//                       room level that decays quickly.
//   • speechSegments  — separate spoken phrases, found as speech-band energy
//                       above the clip's own noise floor (so a quiet scratch
//                       track still segments).
//   • prepareForSpeech — high-pass + gain so a faint callout is audible to the
//                       recognizer, soft-limited so the clap doesn't clip.
//

import Foundation

enum AudioSignal {

    // MARK: Clap

    /// Every clap-like transient as (seconds, score), in time order.
    static func clapCandidates(_ samples: [Float], sampleRate: Double) -> [(time: Double, score: Float)] {
        let hop = Int(sampleRate * 0.01)                 // 10 ms frames
        guard hop > 0, samples.count > hop * 40 else { return [] }
        let rms = frameRMS(samples, frame: hop)
        var out: [(time: Double, score: Float)] = []
        var i = 30
        while i < rms.count - 1 {
            defer { i += 1 }
            let level = max(rms[i], rms[i + 1])           // onset may straddle frames
            guard level > 0.05 else { continue }          // louder than ~-26 dBFS
            var background: Float = 0
            for j in (i - 30)..<(i - 3) { background += rms[j] }
            background /= 27
            let justBefore = max(rms[i - 1], rms[i - 2], rms[i - 3])
            let jump = level / max(justBefore, 1e-5)       // near-instant attack
            let aboveRoom = level / max(background, 1e-5)
            guard jump > 3, aboveRoom > 8 else { continue }
            // A clap rings out quickly; sustained loud audio (shouting) doesn't.
            let later = i + 25 < rms.count ? rms[i + 25] : 0
            guard later < level * 0.5 else { continue }
            out.append((Double(i * hop) / sampleRate, aboveRoom * min(jump, 20)))
            i += 20                                        // one event, not its echo
        }
        return out
    }

    /// The slate clap: the EARLIEST strong transient (claps come before the
    /// action, and later bangs are usually props, doors, or footsteps).
    static func clapTime(_ samples: [Float], sampleRate: Double) -> Double? {
        // Real slate claps on test footage scored 70–1000; doors / props /
        // dialogue onsets that slipped through scored < 40.
        let candidates = clapCandidates(samples, sampleRate: sampleRate).filter { $0.score >= 50 }
        guard let best = candidates.map(\.score).max() else { return nil }
        return candidates.first { $0.score >= best * 0.35 }?.time
    }

    // MARK: Phrases

    /// Spoken phrases as (start, end) seconds, padded, gaps < 0.3 s merged,
    /// long phrases split into ≤ 8 s pieces.
    static func speechSegments(_ samples: [Float], sampleRate: Double) -> [(start: Double, end: Double)] {
        let frame = Int(sampleRate * 0.02)              // 20 ms
        guard frame > 0, samples.count > frame * 10 else { return [] }
        let band = lowPass(highPass(highPass(samples, cutoff: 300, sampleRate: sampleRate),
                                    cutoff: 300, sampleRate: sampleRate),
                           cutoff: 3400, sampleRate: sampleRate)
        let db = frameRMS(band, frame: frame).map { 20 * log10(max($0, 1e-6)) }
        let sorted = db.sorted()
        let floor = sorted[Int(Double(sorted.count) * 0.2)]
        let threshold = max(floor + 4, -62)
        let dt = Double(frame) / sampleRate
        let total = Double(samples.count) / sampleRate

        var segments: [(start: Double, end: Double)] = []
        var runStart: Int?
        for (i, v) in db.enumerated() {
            if v > threshold { if runStart == nil { runStart = i } }
            else if let s = runStart {
                segments.append((Double(s) * dt, Double(i) * dt)); runStart = nil
            }
        }
        if let s = runStart { segments.append((Double(s) * dt, total)) }

        // Merge short gaps, drop blips, pad, split long phrases.
        var merged: [(start: Double, end: Double)] = []
        for seg in segments {
            if let last = merged.last, seg.start - last.end < 0.3 { merged[merged.count - 1].end = seg.end }
            else { merged.append(seg) }
        }
        var out: [(start: Double, end: Double)] = []
        for seg in merged where seg.end - seg.start >= 0.3 {
            var a = max(0, seg.start - 0.2)
            let b = min(total, seg.end + 0.2)
            while b - a > 8 { out.append((a, a + 8)); a += 8 }
            out.append((a, b))
        }
        return out
    }

    // MARK: Prep for the recognizer

    /// Remove rumble, raise a quiet track (up to +30 dB) by its speech level
    /// rather than its peak (the clap), and soft-limit.
    static func prepareForSpeech(_ samples: [Float]) -> [Float] {
        let filtered = highPass(samples, cutoff: 120, sampleRate: 16_000)
        let mags = filtered.map { abs($0) }.sorted()
        guard let p98 = mags.isEmpty ? nil : mags[min(mags.count - 1, Int(Double(mags.count) * 0.98))],
              p98 > 0 else { return filtered }
        let gain = min(max(0.25 / p98, 1), 31.6)
        return filtered.map { tanhf($0 * gain) }
    }

    // MARK: Filters

    static func frameRMS(_ x: [Float], frame: Int) -> [Float] {
        stride(from: 0, to: x.count - frame + 1, by: frame).map { i in
            var acc: Float = 0
            for j in i..<(i + frame) { acc += x[j] * x[j] }
            return (acc / Float(frame)).squareRoot()
        }
    }

    static func highPass(_ x: [Float], cutoff: Double, sampleRate: Double) -> [Float] {
        guard !x.isEmpty else { return x }
        let rc = 1 / (2 * Double.pi * cutoff), dt = 1 / sampleRate
        let a = Float(rc / (rc + dt))
        var y = [Float](repeating: 0, count: x.count)
        for i in 1..<x.count { y[i] = a * (y[i - 1] + x[i] - x[i - 1]) }
        return y
    }

    static func lowPass(_ x: [Float], cutoff: Double, sampleRate: Double) -> [Float] {
        guard !x.isEmpty else { return x }
        let rc = 1 / (2 * Double.pi * cutoff), dt = 1 / sampleRate
        let a = Float(dt / (rc + dt))
        var y = [Float](repeating: 0, count: x.count)
        y[0] = x[0]
        for i in 1..<x.count { y[i] = y[i - 1] + a * (x[i] - y[i - 1]) }
        return y
    }
}
