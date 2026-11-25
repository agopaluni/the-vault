//
//  NLEExport.swift
//  The Vault
//
//  Hand-off files an editor opens directly — no copies of the footage:
//
//   • Premiere Pro / DaVinci Resolve: Final Cut Pro 7 XML ("xmeml"). One bin
//     per scene; clips named "1B T1"; Scene / Take / Good (circled) in the
//     logging fields Premiere shows as columns; shot size + location as the
//     log note. Optionally the Sketch as a sequence.
//   • Final Cut Pro: FCPXML 1.10. Keyword collections per scene; circled
//     takes as Favorites; Scene/Take in FCP's own metadata fields. Optionally
//     the Sketch as a project.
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
    let hasAudio: Bool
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
}

/// One entry in the Sketch timeline: a clip, or a card (an empty gap with its text).
enum ExportTimelineEntry {
    case clip(id: String, section: String?)
    case card(text: String, frames: Int, section: String?)
}

enum NLEExport {

    // MARK: Premiere Pro / Resolve — FCP7 XML (xmeml v4)

    static func premiereXML(project: String, clips: [ExportClip], timeline: [ExportTimelineEntry]?,
                            timelineName: String) -> String {
        var x = XML()
        x.raw("<?xml version=\"1.0\" encoding=\"UTF-8\"?>")
        x.raw("<!DOCTYPE xmeml>")
        x.open("xmeml", ["version": "4"])
        x.open("project")
        x.leaf("name", project)
        x.open("children")
        var seenFile = Set<String>()
        let bins = Dictionary(grouping: clips, by: \.bin)
        for binName in orderedBins(clips) {
            x.open("bin")
            x.leaf("name", binName)
            x.open("children")
            for clip in bins[binName] ?? [] {
                x.open("clip", ["id": "masterclip-\(clip.id)"])
                x.leaf("masterclipid", "masterclip-\(clip.id)")
                x.leaf("ismasterclip", "TRUE")
                x.leaf("name", clip.name)
                x.leaf("duration", "\(clip.durationFrames)")
                rate(&x, clip.rate)
                x.open("media"); x.open("video"); x.open("track")
                clipItem(&x, clip, idSuffix: "m", start: -1, end: -1, inFrame: 0, outFrame: clip.durationFrames,
                         includeFile: seenFile.insert(clip.id).inserted)
                x.close("track"); x.close("video"); x.close("media")
                logging(&x, clip)
                x.close("clip")
            }
            x.close("children")
            x.close("bin")
        }
        if let timeline, !timeline.isEmpty {
            sequence(&x, name: timelineName, clips: clips, entries: timeline, seenFile: &seenFile)
        }
        x.close("children")
        x.close("project")
        x.close("xmeml")
        return x.text
    }

    private static func rate(_ x: inout XML, _ r: ExportRate) {
        x.open("rate"); x.leaf("timebase", "\(r.timebase)"); x.leaf("ntsc", r.ntsc ? "TRUE" : "FALSE"); x.close("rate")
    }

    private static func clipItem(_ x: inout XML, _ clip: ExportClip, idSuffix: String, start: Int, end: Int,
                                 inFrame: Int, outFrame: Int, includeFile: Bool) {
        x.open("clipitem", ["id": "clipitem-\(clip.id)-\(idSuffix)"])
        x.leaf("masterclipid", "masterclip-\(clip.id)")
        x.leaf("name", clip.name)
        x.leaf("duration", "\(clip.durationFrames)")
        rate(&x, clip.rate)
        x.leaf("start", "\(start)"); x.leaf("end", "\(end)")
        x.leaf("in", "\(inFrame)"); x.leaf("out", "\(outFrame)")
        if includeFile {
            x.open("file", ["id": "file-\(clip.id)"])
            x.leaf("name", clip.url.lastPathComponent)
            x.leaf("pathurl", pathURL(clip.url))
            rate(&x, clip.rate)
            x.leaf("duration", "\(clip.durationFrames)")
            x.open("timecode")
            rate(&x, clip.rate)
            x.leaf("string", clip.timecode?.string ?? "00:00:00:00")
            x.leaf("frame", "\(clip.startFrame)")
            x.leaf("displayformat", "NDF")
            x.close("timecode")
            x.open("media")
            x.open("video"); x.open("samplecharacteristics")
            x.leaf("width", "\(clip.width)"); x.leaf("height", "\(clip.height)")
            x.close("samplecharacteristics"); x.close("video")
            if clip.hasAudio {
                x.open("audio"); x.leaf("channelcount", "2"); x.close("audio")
            }
            x.close("media")
            x.close("file")
        } else {
            x.empty("file", ["id": "file-\(clip.id)"])
        }
        x.close("clipitem")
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

    private static func sequence(_ x: inout XML, name: String, clips: [ExportClip],
                                 entries: [ExportTimelineEntry], seenFile: inout Set<String>) {
        let byID = Dictionary(uniqueKeysWithValues: clips.map { ($0.id, $0) })
        let rate = mostCommonRate(clips)
        var playhead = 0
        var items: [(clip: ExportClip, start: Int, end: Int, n: Int)] = []
        var markers: [(name: String, frame: Int)] = []
        var lastSection: String?
        for (n, entry) in entries.enumerated() {
            let section: String?
            let length: Int
            switch entry {
            case .clip(let id, let s):
                section = s
                guard let clip = byID[id] else { continue }
                length = clip.durationFrames
                items.append((clip, playhead, playhead + length, n))
            case .card(let text, let frames, let s):
                section = s
                length = frames
                markers.append(("Card: \(text)", playhead))
            }
            if let section, section != lastSection { markers.append((section, playhead)); lastSection = section }
            playhead += length
        }
        x.open("sequence", ["id": "sequence-1"])
        x.leaf("name", name)
        x.leaf("duration", "\(playhead)")
        self.rate(&x, rate)
        x.open("media")
        x.open("video")
        x.open("track")
        for it in items {
            clipItem(&x, it.clip, idSuffix: "s\(it.n)", start: it.start, end: it.end,
                     inFrame: 0, outFrame: it.clip.durationFrames, includeFile: seenFile.insert(it.clip.id).inserted)
        }
        x.close("track")
        x.close("video")
        x.close("media")
        for m in markers {
            x.open("marker"); x.leaf("name", m.name); x.leaf("in", "\(m.frame)"); x.leaf("out", "-1"); x.close("marker")
        }
        x.close("sequence")
    }

    // MARK: Final Cut Pro — FCPXML 1.10

    static func fcpxml(project: String, clips: [ExportClip], timeline: [ExportTimelineEntry]?,
                       timelineName: String) -> String {
        // Resources: one format per (rate, size), one asset per file.
        var formats: [String: String] = [:]   // key → id
        var resources: [(String, [String: String], [String: String]?)] = []
        var nextID = 1
        func formatID(_ c: ExportClip) -> String {
            let key = "\(c.rate.num)/\(c.rate.den)/\(c.width)x\(c.height)"
            if let id = formats[key] { return id }
            let id = "r\(nextID)"; nextID += 1
            formats[key] = id
            resources.append(("format", ["id": id, "frameDuration": c.rate.time(1),
                                         "width": "\(c.width)", "height": "\(c.height)"], nil))
            return id
        }
        var assetIDs: [String: String] = [:]
        for c in clips {
            let f = formatID(c)
            let id = "r\(nextID)"; nextID += 1
            assetIDs[c.id] = id
            var attrs = ["id": id, "name": c.url.deletingPathExtension().lastPathComponent,
                         "start": c.rate.time(c.startFrame), "duration": c.rate.time(c.durationFrames),
                         "hasVideo": "1", "format": f]
            if c.hasAudio { attrs["hasAudio"] = "1"; attrs["audioSources"] = "1"; attrs["audioChannels"] = "2"; attrs["audioRate"] = "48000" }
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
            x.open("asset-clip", ["ref": assetIDs[c.id]!, "name": c.name, "start": c.rate.time(c.startFrame),
                                  "duration": c.rate.time(c.durationFrames), "format": formatID(c), "tcFormat": "NDF"])
            if !c.logNote.isEmpty { x.leaf("note", c.logNote) }
            // Keyword collections = bins; circled = Favorite.
            x.empty("keyword", ["start": c.rate.time(c.startFrame), "duration": c.rate.time(c.durationFrames),
                                "value": ([c.bin] + (c.shotSize.map { [$0] } ?? [])).joined(separator: ", ")])
            if c.circled {
                x.empty("rating", ["start": c.rate.time(c.startFrame), "duration": c.rate.time(c.durationFrames),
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
        if let timeline, !timeline.isEmpty {
            let byID = Dictionary(uniqueKeysWithValues: clips.map { ($0.id, $0) })
            let seqRate = mostCommonRate(clips)
            let seqFormat = clips.first { $0.rate == seqRate }.map(formatID) ?? formatID(clips[0])
            // Sequence time is counted in sequence frames.
            func seqFrames(_ c: ExportClip) -> Int {
                Int((Double(c.durationFrames) / c.rate.fps * seqRate.fps).rounded(.down))
            }
            var total = 0
            for e in timeline {
                switch e {
                case .clip(let id, _): if let c = byID[id] { total += seqFrames(c) }
                case .card(_, let f, _): total += f
                }
            }
            x.open("project", ["name": timelineName])
            x.open("sequence", ["format": seqFormat, "duration": seqRate.time(total), "tcStart": "0s",
                                "tcFormat": "NDF", "audioLayout": "stereo", "audioRate": "48k"])
            x.open("spine")
            var playhead = 0
            var lastSection: String?
            for e in timeline {
                switch e {
                case .clip(let id, let section):
                    guard let c = byID[id] else { continue }
                    let len = seqFrames(c)
                    x.open("asset-clip", ["ref": assetIDs[id]!, "name": c.name, "offset": seqRate.time(playhead),
                                          "start": c.rate.time(c.startFrame), "duration": seqRate.time(len),
                                          "format": formatID(c), "tcFormat": "NDF"])
                    if let section, section != lastSection {
                        x.empty("marker", ["start": c.rate.time(c.startFrame), "duration": c.rate.time(1), "value": section])
                        lastSection = section
                    }
                    x.close("asset-clip")
                    playhead += len
                case .card(let text, let frames, let section):
                    x.open("gap", ["name": text, "offset": seqRate.time(playhead), "start": "3600s",
                                   "duration": seqRate.time(frames)])
                    let label = section.map { $0 != lastSection ? "\($0) — \(text)" : text } ?? text
                    x.empty("marker", ["start": "3600s", "duration": seqRate.time(1), "value": label])
                    if section != nil { lastSection = section }
                    x.close("gap")
                    playhead += frames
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
