//
//  NLEExport.swift
//  The Vault
//
//  Hand-off files an editor opens directly — no copies of the footage:
//
//   • Premiere Pro / DaVinci Resolve: Final Cut Pro 7 XML ("xmeml"), laid out
//     the way Premiere writes it (master clips with linked picture + sound,
//     sequences with a format and linked A/V clip items). One bin per scene;
//     clips named "1B T1"; Scene / Take / Good (circled) in the logging fields
//     Premiere shows as columns; shot size + location as the log note.
//   • Final Cut Pro: FCPXML 1.10. Keyword collections per scene; circled
//     takes as Favorites; Scene/Take in FCP's own metadata fields.
//
//  Timelines: a sequence (FCP: project) per scene number — Scene 1 holds 1A,
//  1B, 1B2… in order, a marker at each setup — in a "Scene Timelines" bin,
//  and optionally the Sketch.
//
//  Pure (no store, no UI) so the output can be validated against FCP's DTD.
//

import Foundation

/// A frame rate as the two formats spell it.
struct ExportRate: Hashable {
    let num: Int          // frame duration numerator   (1001 for 23.976)
    let den: Int          // frame duration denominator (24000 for 23.976)
    let timebase: Int     // nominal fps (24)
    let ntsc: Bool

    static func from(_ fps: Double?) -> ExportRate {
        let f = fps ?? 23.976
        let table: [(Double, ExportRate)] = [
            (23.976, ExportRate(num: 1001, den: 24000, timebase: 24, ntsc: true)),
            (24, ExportRate(num: 100, den: 2400, timebase: 24, ntsc: false)),
            (25, ExportRate(num: 100, den: 2500, timebase: 25, ntsc: false)),
            (29.97, ExportRate(num: 1001, den: 30000, timebase: 30, ntsc: true)),
            (30, ExportRate(num: 100, den: 3000, timebase: 30, ntsc: false)),
            (50, ExportRate(num: 100, den: 5000, timebase: 50, ntsc: false)),
            (59.94, ExportRate(num: 1001, den: 60000, timebase: 60, ntsc: true)),
            (60, ExportRate(num: 100, den: 6000, timebase: 60, ntsc: false))
        ]
        return table.min { abs($0.0 - f) < abs($1.0 - f) }!.1
    }

    var fps: Double { Double(den) / Double(num) }

    /// FCPXML rational time for a frame count: "1001/24000s" × n.
    func time(_ frames: Int) -> String {
        frames == 0 ? "0s" : "\(frames * num)/\(den)s"
    }
}

struct ExportClip: Identifiable {
    let id: String                // unique within the export ("c1")
    let name: String              // "1B T1", "2D Insert — Laptop screen"
    let url: URL
    let durationFrames: Int
    let rate: ExportRate
    let width: Int
    let height: Int
    /// Audio channels in the file (0 = no sound).
    let audioChannels: Int
    let timecode: SourceTimecode?
    let scene: String?
    let take: Int?
    let circled: Bool
    let shotSize: String?
    let location: String?
    let note: String?
    let bin: String               // "Scene 1B", "Room Tone", "No Slate"

    var logNote: String { [shotSize, location, note].compactMap { $0 }.joined(separator: " · ") }
    /// Timecode frames at this clip's nominal rate (0 when unknown).
    var startFrame: Int { timecode?.frames ?? 0 }
    var hasAudio: Bool { audioChannels > 0 }
    /// Where Final Cut thinks the media starts: it reads a QuickTime timecode
    /// track, but not the timecode Sony keeps in an MP4's XML (sidecar or
    /// embedded), so those clips start at 0 there.
    var fcpStartFrame: Int { timecode?.origin == .quickTime ? startFrame : 0 }
}

/// One entry in a timeline: a clip, or a card (an empty gap with its text).
enum ExportTimelineEntry {
    case clip(id: String, section: String?)
    case card(text: String, frames: Int, section: String?)
}

/// A sequence (Premiere/Resolve) or project (Final Cut) to build.
struct ExportTimeline {
    let name: String
    let entries: [ExportTimelineEntry]
    /// The bin it goes in (Premiere/Resolve); nil = top level.
    let bin: String?
}

enum NLEExport {

    static let sceneTimelinesBin = "Scene Timelines"

    /// The scene a setup belongs to: its leading number ("1B2" → "1",
    /// "12A" → "12"); a code without one is its own scene.
    static func sceneNumber(_ setup: String) -> String {
        let digits = setup.prefix { $0.isNumber }
        return digits.isEmpty ? setup : String(digits)
    }

    /// One timeline per scene ("Scene 1" = 1, 1A, 1B, 1B2…), every setup's
    /// clips in scene/take order, with a marker where each setup starts.
    static func sceneTimelines(_ clips: [ExportClip]) -> [ExportTimeline] {
        var order: [String] = []
        var groups: [String: [ExportClip]] = [:]
        for c in clips where c.bin.hasPrefix("Scene ") {
            guard let setup = c.scene else { continue }
            let n = sceneNumber(setup)
            if groups[n] == nil { order.append(n) }
            groups[n, default: []].append(c)
        }
        return order.map { n in
            ExportTimeline(name: "Scene \(n)",
                           entries: (groups[n] ?? []).map { .clip(id: $0.id, section: $0.scene) },
                           bin: sceneTimelinesBin)
        }
    }

    // MARK: Premiere Pro / Resolve — FCP7 XML (xmeml v4)

    static func premiereXML(project: String, clips: [ExportClip], timelines: [ExportTimeline]) -> String {
        var x = XML()
        x.raw("<?xml version=\"1.0\" encoding=\"UTF-8\"?>")
        x.raw("<!DOCTYPE xmeml>")
        x.open("xmeml", ["version": "4"])
        x.open("project")
        x.leaf("name", project)
        x.open("children")
        var defined = Set<String>()      // files already written out in full
        let bins = Dictionary(grouping: clips, by: \.bin)
        for binName in orderedBins(clips) {
            x.open("bin")
            x.leaf("name", binName)
            x.open("children")
            for clip in bins[binName] ?? [] { masterClip(&x, clip, defined: &defined) }
            x.close("children")
            x.close("bin")
        }
        let byID = Dictionary(uniqueKeysWithValues: clips.map { ($0.id, $0) })
        var n = 0
        for t in timelines where t.bin == nil {
            n += 1
            sequence(&x, t, index: n, byID: byID, all: clips, defined: &defined)
        }
        var timelineBins: [String] = []
        for t in timelines { if let b = t.bin, !timelineBins.contains(b) { timelineBins.append(b) } }
        for b in timelineBins {
            x.open("bin")
            x.leaf("name", b)
            x.open("children")
            for t in timelines where t.bin == b {
                n += 1
                sequence(&x, t, index: n, byID: byID, all: clips, defined: &defined)
            }
            x.close("children")
            x.close("bin")
        }
        x.close("children")
        x.close("project")
        x.close("xmeml")
        return x.text
    }

    private static func rate(_ x: inout XML, _ r: ExportRate) {
        x.open("rate"); x.leaf("timebase", "\(r.timebase)"); x.leaf("ntsc", r.ntsc ? "TRUE" : "FALSE"); x.close("rate")
    }

    /// A bin's master clip: picture and (when there is sound) a stereo/mono
    /// audio item, so Premiere brings the clip in with its sound.
    private static func masterClip(_ x: inout XML, _ c: ExportClip, defined: inout Set<String>) {
        let mid = "masterclip-\(c.id)"
        x.open("clip", ["id": mid, "explodedTracks": "true"])
        x.leaf("masterclipid", mid)
        x.leaf("ismasterclip", "TRUE")
        x.leaf("duration", "\(c.durationFrames)")
        rate(&x, c.rate)
        x.leaf("in", "-1"); x.leaf("out", "-1")
        x.leaf("name", c.name)
        x.open("media")
        x.open("video"); x.open("track")
        x.open("clipitem", ["id": "clipitem-\(c.id)-mv"])
        x.leaf("masterclipid", mid)
        x.leaf("name", c.name)
        x.leaf("enabled", "TRUE")
        x.leaf("duration", "\(c.durationFrames)")
        rate(&x, c.rate)
        x.leaf("in", "-1"); x.leaf("out", "-1")
        file(&x, c, defined: &defined)
        x.close("clipitem")
        x.close("track"); x.close("video")
        if c.hasAudio {
            // Premiere's layout: a stereo clip is two linked mono items
            // (source channels 1 and 2), one per audio track.
            x.open("audio")
            for ch in 1...c.audioChannels {
                x.open("track")
                x.open("clipitem", ["id": "clipitem-\(c.id)-ma\(ch)", "premiereChannelType": channelType(c)])
                x.leaf("masterclipid", mid)
                x.leaf("name", c.name)
                x.leaf("enabled", "TRUE")
                x.leaf("duration", "\(c.durationFrames)")
                rate(&x, c.rate)
                x.leaf("in", "-1"); x.leaf("out", "-1")
                file(&x, c, defined: &defined)
                sourceTrack(&x, ch)
                x.close("clipitem")
                x.close("track")
            }
            x.close("audio")
        }
        x.close("media")
        logging(&x, c)
        x.close("clip")
    }

    private static func channelType(_ c: ExportClip) -> String { c.audioChannels == 1 ? "mono" : "stereo" }

    private static func sourceTrack(_ x: inout XML, _ channel: Int) {
        x.open("sourcetrack"); x.leaf("mediatype", "audio"); x.leaf("trackindex", "\(channel)"); x.close("sourcetrack")
    }

    /// The media file: in full the first time, by reference after that.
    private static func file(_ x: inout XML, _ c: ExportClip, defined: inout Set<String>) {
        let id = "file-\(c.id)"
        guard defined.insert(id).inserted else { x.empty("file", ["id": id]); return }
        x.open("file", ["id": id])
        x.leaf("name", c.url.lastPathComponent)
        x.leaf("pathurl", pathURL(c.url))
        rate(&x, c.rate)
        x.leaf("duration", "\(c.durationFrames)")
        x.open("timecode")
        rate(&x, c.rate)
        x.leaf("string", c.timecode?.string ?? "00:00:00:00")
        x.leaf("frame", "\(c.startFrame)")
        x.leaf("displayformat", "NDF")
        x.close("timecode")
        x.open("media")
        x.open("video")
        videoCharacteristics(&x, rate: c.rate, width: c.width, height: c.height)
        x.close("video")
        if c.hasAudio {
            x.open("audio")
            audioCharacteristics(&x)
            x.leaf("channelcount", "\(c.audioChannels)")
            x.close("audio")
        }
        x.close("media")
        x.close("file")
    }

    private static func videoCharacteristics(_ x: inout XML, rate r: ExportRate, width: Int, height: Int) {
        x.open("samplecharacteristics")
        rate(&x, r)
        x.leaf("width", "\(width)"); x.leaf("height", "\(height)")
        x.leaf("anamorphic", "FALSE"); x.leaf("pixelaspectratio", "square"); x.leaf("fielddominance", "none")
        x.close("samplecharacteristics")
    }

    private static func audioCharacteristics(_ x: inout XML) {
        x.open("samplecharacteristics"); x.leaf("depth", "16"); x.leaf("samplerate", "48000"); x.close("samplecharacteristics")
    }

    private static func logging(_ x: inout XML, _ clip: ExportClip) {
        x.open("logginginfo")
        x.leaf("scene", clip.scene ?? "")
        x.leaf("shottake", clip.take.map(String.init) ?? "")
        x.leaf("lognote", clip.logNote)
        x.leaf("good", clip.circled ? "TRUE" : "FALSE")
        x.close("logginginfo")
        if clip.circled {
            x.open("labels"); x.leaf("label2", "Mango"); x.close("labels")
        }
    }

    /// A clip's length in another rate's frames.
    static func frames(_ c: ExportClip, at r: ExportRate) -> Int {
        c.rate == r ? c.durationFrames : max(1, Int((Double(c.durationFrames) / c.rate.fps * r.fps).rounded(.down)))
    }

    private static func sequence(_ x: inout XML, _ t: ExportTimeline, index: Int, byID: [String: ExportClip],
                                 all: [ExportClip], defined: inout Set<String>) {
        let used = t.entries.compactMap { e -> ExportClip? in if case .clip(let id, _) = e { return byID[id] }; return nil }
        let seqRate = mostCommonRate(used.isEmpty ? all : used)
        let frameClip = used.first { $0.rate == seqRate } ?? used.first ?? all.first
        var playhead = 0
        var items: [(clip: ExportClip, start: Int, end: Int)] = []
        var markers: [(name: String, frame: Int)] = []
        var lastSection: String?
        for entry in t.entries {
            let section: String?
            let length: Int
            switch entry {
            case .clip(let id, let s):
                section = s
                guard let clip = byID[id] else { continue }
                length = frames(clip, at: seqRate)
                items.append((clip, playhead, playhead + length))
            case .card(let text, let f, let s):
                section = s
                length = f
                markers.append(("Card: \(text)", playhead))
            }
            if let section, section != lastSection { markers.append((section, playhead)); lastSection = section }
            playhead += length
        }
        let seq = "sequence-\(index)"
        x.open("sequence", ["id": seq, "explodedTracks": "true"])
        x.leaf("name", t.name)
        x.leaf("duration", "\(playhead)")
        rate(&x, seqRate)
        x.open("timecode")
        rate(&x, seqRate)
        x.leaf("string", "00:00:00:00"); x.leaf("frame", "0"); x.leaf("displayformat", "NDF")
        x.close("timecode")
        x.open("media")
        x.open("video")
        x.open("format")
        videoCharacteristics(&x, rate: seqRate, width: frameClip?.width ?? 1920, height: frameClip?.height ?? 1080)
        x.close("format")
        x.open("track")
        // Each item's position on its track (1-based), for the A/V links:
        // video on V1, sound channel 1 on A1 and channel 2 on A2.
        var index: [[Int: Int]] = [[:], [:], [:]]
        for (i, it) in items.enumerated() {
            index[0][i] = index[0].count + 1
            for ch in 1...2 where it.clip.audioChannels >= ch { index[ch][i] = index[ch].count + 1 }
        }
        for (i, it) in items.enumerated() {
            seqItem(&x, it.clip, seq: seq, i: i, track: 0, index: index, start: it.start, end: it.end,
                    rate: seqRate, defined: &defined)
        }
        x.leaf("enabled", "TRUE"); x.leaf("locked", "FALSE")
        x.close("track")
        x.close("video")
        x.open("audio")
        x.leaf("numOutputChannels", "2")
        x.open("format"); audioCharacteristics(&x); x.close("format")
        x.open("outputs")
        for ch in 1...2 {
            x.open("group"); x.leaf("index", "\(ch)"); x.leaf("numchannels", "1"); x.leaf("downmix", "0")
            x.open("channel"); x.leaf("index", "\(ch)"); x.close("channel"); x.close("group")
        }
        x.close("outputs")
        for ch in 1...2 {
            x.open("track", ["currentExplodedTrackIndex": "\(ch - 1)", "totalExplodedTrackCount": "2",
                             "premiereTrackType": "Stereo"])
            for (i, it) in items.enumerated() where it.clip.audioChannels >= ch {
                seqItem(&x, it.clip, seq: seq, i: i, track: ch, index: index, start: it.start, end: it.end,
                        rate: seqRate, defined: &defined)
            }
            x.leaf("enabled", "TRUE"); x.leaf("locked", "FALSE")
            x.close("track")
        }
        x.close("audio")
        x.close("media")
        for m in markers {
            x.open("marker"); x.leaf("name", m.name); x.leaf("in", "\(m.frame)"); x.leaf("out", "-1"); x.close("marker")
        }
        x.close("sequence")
    }

    /// A clip on a sequence track (0 = V1, 1 = A1, 2 = A2), linked to its
    /// picture and sound partners.
    private static func seqItem(_ x: inout XML, _ c: ExportClip, seq: String, i: Int, track: Int, index: [[Int: Int]],
                                start: Int, end: Int, rate r: ExportRate, defined: inout Set<String>) {
        func itemID(_ t: Int) -> String { "\(seq)-\(t == 0 ? "v" : "a\(t)")-\(i + 1)" }
        var attrs = ["id": itemID(track)]
        if track > 0 { attrs["premiereChannelType"] = channelType(c) }
        x.open("clipitem", attrs)
        x.leaf("masterclipid", "masterclip-\(c.id)")
        x.leaf("name", c.name)
        x.leaf("enabled", "TRUE")
        x.leaf("duration", "\(frames(c, at: r))")
        rate(&x, r)
        x.leaf("start", "\(start)"); x.leaf("end", "\(end)")
        x.leaf("in", "0"); x.leaf("out", "\(end - start)")
        file(&x, c, defined: &defined)
        if track > 0 { sourceTrack(&x, track) }
        if c.hasAudio {
            for t in 0...2 {
                guard let n = index[t][i] else { continue }
                link(&x, itemID(t), t == 0 ? "video" : "audio", track: max(t, 1), clipIndex: n)
            }
        }
        if c.circled { x.open("labels"); x.leaf("label2", "Mango"); x.close("labels") }
        x.close("clipitem")
    }

    private static func link(_ x: inout XML, _ ref: String, _ type: String, track: Int, clipIndex: Int) {
        x.open("link")
        x.leaf("linkclipref", ref); x.leaf("mediatype", type)
        x.leaf("trackindex", "\(track)"); x.leaf("clipindex", "\(clipIndex)")
        if type == "audio" { x.leaf("groupindex", "1") }
        x.close("link")
    }

    // MARK: Final Cut Pro — FCPXML 1.10

    static func fcpxml(project: String, clips: [ExportClip], timelines: [ExportTimeline]) -> String {
        // Resources: one format per (rate, size), one asset per file.
        var formats: [String: String] = [:]   // key → id
        var resources: [(String, [String: String], [String: String]?)] = []
        var nextID = 1
        func formatID(_ c: ExportClip) -> String {
            let key = "\(c.rate.num)/\(c.rate.den)/\(c.width)x\(c.height)"
            if let id = formats[key] { return id }
            let id = "r\(nextID)"; nextID += 1
            formats[key] = id
            var attrs = ["id": id, "frameDuration": c.rate.time(1), "width": "\(c.width)", "height": "\(c.height)"]
            if let name = fcpFormatName(c) { attrs["name"] = name }
            resources.append(("format", attrs, nil))
            return id
        }
        var assetIDs: [String: String] = [:]
        for c in clips {
            let f = formatID(c)
            let id = "r\(nextID)"; nextID += 1
            assetIDs[c.id] = id
            var attrs = ["id": id, "name": c.url.deletingPathExtension().lastPathComponent,
                         "start": c.rate.time(c.fcpStartFrame), "duration": c.rate.time(c.durationFrames),
                         "hasVideo": "1", "format": f]
            if c.hasAudio {
                attrs["hasAudio"] = "1"; attrs["audioSources"] = "1"
                attrs["audioChannels"] = "\(c.audioChannels)"; attrs["audioRate"] = "48000"
            }
            resources.append(("asset", attrs, ["src": c.url.absoluteString]))
        }

        var x = XML()
        x.raw("<?xml version=\"1.0\" encoding=\"UTF-8\"?>")
        x.raw("<!DOCTYPE fcpxml>")
        x.open("fcpxml", ["version": "1.10"])
        x.open("resources")
        for (kind, attrs, rep) in resources {
            if let rep {
                x.open(kind, attrs)
                x.empty("media-rep", ["kind": "original-media", "src": rep["src"]!])
                x.close(kind)
            } else {
                x.empty(kind, attrs)
            }
        }
        x.close("resources")
        x.open("library")
        x.open("event", ["name": project])
        for c in clips {
            x.open("asset-clip", ["ref": assetIDs[c.id]!, "name": c.name, "start": c.rate.time(c.fcpStartFrame),
                                  "duration": c.rate.time(c.durationFrames), "format": formatID(c), "tcFormat": "NDF"])
            if !c.logNote.isEmpty { x.leaf("note", c.logNote) }
            // Keyword collections = bins; circled = Favorite.
            x.empty("keyword", ["start": c.rate.time(c.fcpStartFrame), "duration": c.rate.time(c.durationFrames),
                                "value": ([c.bin] + (c.shotSize.map { [$0] } ?? [])).joined(separator: ", ")])
            if c.circled {
                x.empty("rating", ["start": c.rate.time(c.fcpStartFrame), "duration": c.rate.time(c.durationFrames),
                                   "value": "favorite"])
            }
            var md: [(String, String)] = []
            if let s = c.scene { md.append(("com.apple.proapps.studio.scene", s)) }
            if let t = c.take { md.append(("com.apple.proapps.studio.shot", String(t))) }
            if !md.isEmpty {
                x.open("metadata")
                for (k, v) in md { x.empty("md", ["key": k, "value": v]) }
                x.close("metadata")
            }
            x.close("asset-clip")
        }
        let byID = Dictionary(uniqueKeysWithValues: clips.map { ($0.id, $0) })
        for t in timelines where !t.entries.isEmpty {
            let used = t.entries.compactMap { e -> ExportClip? in if case .clip(let id, _) = e { return byID[id] }; return nil }
            let seqRate = mostCommonRate(used.isEmpty ? clips : used)
            let seqFormat = (used + clips).first { $0.rate == seqRate }.map(formatID) ?? formatID(clips[0])
            var total = 0
            for e in t.entries {
                switch e {
                case .clip(let id, _): if let c = byID[id] { total += frames(c, at: seqRate) }
                case .card(_, let f, _): total += f
                }
            }
            x.open("project", ["name": t.name])
            x.open("sequence", ["format": seqFormat, "duration": seqRate.time(total), "tcStart": "0s",
                                "tcFormat": "NDF", "audioLayout": "stereo", "audioRate": "48k"])
            x.open("spine")
            var playhead = 0
            var lastSection: String?
            for e in t.entries {
                switch e {
                case .clip(let id, let section):
                    guard let c = byID[id] else { continue }
                    let len = frames(c, at: seqRate)
                    x.open("asset-clip", ["ref": assetIDs[id]!, "name": c.name, "offset": seqRate.time(playhead),
                                          "start": c.rate.time(c.fcpStartFrame), "duration": seqRate.time(len),
                                          "format": formatID(c), "tcFormat": "NDF"])
                    if let section, section != lastSection {
                        x.empty("marker", ["start": c.rate.time(c.fcpStartFrame), "duration": c.rate.time(1), "value": section])
                        lastSection = section
                    }
                    x.close("asset-clip")
                    playhead += len
                case .card(let text, let f, let section):
                    x.open("gap", ["name": text, "offset": seqRate.time(playhead), "start": "3600s",
                                   "duration": seqRate.time(f)])
                    let label = section.map { $0 != lastSection ? "\($0) — \(text)" : text } ?? text
                    x.empty("marker", ["start": "3600s", "duration": seqRate.time(1), "value": label])
                    if section != nil { lastSection = section }
                    x.close("gap")
                    playhead += f
                }
            }
            x.close("spine")
            x.close("sequence")
            x.close("project")
        }
        x.close("event")
        x.close("library")
        x.close("fcpxml")
        return x.text
    }

    /// Final Cut's own name for a standard video format ("FFVideoFormat3840x2160p2398"),
    /// or nil for sizes it has no preset for.
    static func fcpFormatName(_ c: ExportClip) -> String? {
        let rates: [Int: String] = [24000: "2398", 2400: "24", 2500: "25", 30000: "2997", 3000: "30",
                                    5000: "50", 60000: "5994", 6000: "60"]
        guard let r = rates[c.rate.den] else { return nil }
        switch (c.width, c.height) {
        case (1280, 720): return "FFVideoFormat720p\(r)"
        case (1920, 1080): return "FFVideoFormat1080p\(r)"
        case (1440, 1080), (2048, 1080), (3840, 2160), (4096, 2160), (5120, 2160):
            return "FFVideoFormat\(c.width)x\(c.height)p\(r)"
        default: return nil
        }
    }

    // MARK: Helpers

    /// Bins in scene order, then Room Tone, No Slate, Other.
    static func orderedBins(_ clips: [ExportClip]) -> [String] {
        var seen: [String] = []
        for c in clips where !seen.contains(c.bin) { seen.append(c.bin) }
        return seen
    }

    static func mostCommonRate(_ clips: [ExportClip]) -> ExportRate {
        var counts: [ExportRate: Int] = [:]
        for c in clips { counts[c.rate, default: 0] += 1 }
        return counts.max { $0.value < $1.value }?.key ?? ExportRate.from(23.976)
    }

    /// Premiere wants file://localhost/… paths.
    static func pathURL(_ url: URL) -> String {
        url.absoluteString.replacingOccurrences(of: "file:///", with: "file://localhost/")
    }
}

/// A tiny indenting XML writer with escaping.
struct XML {
    private(set) var text = ""
    private var depth = 0

    private static func esc(_ s: String) -> String {
        let legal = String(String.UnicodeScalarView(s.unicodeScalars.filter {
            $0.value >= 0x20 || $0 == "\t" || $0 == "\n" || $0 == "\r"
        }))
        return legal.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    private func attrs(_ a: [String: String]) -> String {
        // Stable order: id/ref/name first, then alphabetical (diff-friendly output).
        let priority = ["id": 0, "ref": 1, "name": 2]
        return a.sorted { (priority[$0.key] ?? 9, $0.key) < (priority[$1.key] ?? 9, $1.key) }
            .map { " \($0.key)=\"\(XML.esc($0.value))\"" }.joined()
    }

    private var pad: String { String(repeating: "    ", count: depth) }
    mutating func raw(_ s: String) { text += s + "\n" }
    mutating func open(_ tag: String, _ a: [String: String] = [:]) { text += "\(pad)<\(tag)\(attrs(a))>\n"; depth += 1 }
    mutating func close(_ tag: String) { depth -= 1; text += "\(pad)</\(tag)>\n" }
    mutating func empty(_ tag: String, _ a: [String: String] = [:]) { text += "\(pad)<\(tag)\(attrs(a))/>\n" }
    mutating func leaf(_ tag: String, _ value: String) { text += "\(pad)<\(tag)>\(XML.esc(value))</\(tag)>\n" }
}
