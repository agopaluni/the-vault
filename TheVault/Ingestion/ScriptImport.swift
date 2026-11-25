//
//  ScriptImport.swift
//  The Vault
//
//  Reads a screenplay and an (optional) shot list on this Mac — nothing is
//  uploaded. Screenplays: Final Draft (.fdx), PDF, Fountain / plain text, and
//  Word / RTF. Shot lists: Excel (.xlsx), CSV, PDF, Word or text, with the
//  columns found by their headers ("Shot", "Scene", "Size", "What we see",
//  "Line / cue"…) so any layout works.
//

import Foundation
import PDFKit

enum ScriptImportError: LocalizedError {
    case unreadable(String)
    case noScenes(String)
    case noShots(String)

    var errorDescription: String? {
        switch self {
        case .unreadable(let name): return "Couldn't read “\(name)”."
        case .noScenes(let name):
            return "Couldn't find any scene headings (INT. / EXT.) in “\(name)”. Is it a screenplay?"
        case .noShots(let name):
            return "Couldn't find shots in “\(name)”. A shot list needs a column of shot numbers like 1A, 1B…"
        }
    }
}

enum ScriptImport {

    // MARK: Screenplay

    static func readScript(_ url: URL) throws -> ScriptBreakdown {
        let name = url.lastPathComponent
        let ext = url.pathExtension.lowercased()
        var paragraphs: [Paragraph]
        switch ext {
        case "fdx":
            guard let data = try? Data(contentsOf: url) else { throw ScriptImportError.unreadable(name) }
            paragraphs = try fdxParagraphs(data, name: name)
        case "pdf":
            guard let doc = PDFDocument(url: url) else { throw ScriptImportError.unreadable(name) }
            paragraphs = pdfParagraphs(doc)
        default:
            guard let text = plainText(url) else { throw ScriptImportError.unreadable(name) }
            paragraphs = textParagraphs(text)
        }
        let scenes = buildScenes(paragraphs)
        guard !scenes.isEmpty else { throw ScriptImportError.noScenes(name) }
        return ScriptBreakdown(sourceName: name, importedAt: Date(), scenes: scenes)
    }

    /// A screenplay element, whatever file it came from.
    enum Kind { case heading, action, character, parenthetical, dialogue, transition }
    struct Paragraph { var kind: Kind; var text: String; var number: String? = nil }

    // Final Draft: typed paragraphs, optional scene numbers.
    static func fdxParagraphs(_ data: Data, name: String) throws -> [Paragraph] {
        guard let doc = try? XMLDocument(data: data, options: ScriptImport.safeXML),
              let nodes = try? doc.nodes(forXPath: "//Content/Paragraph") else {
            throw ScriptImportError.unreadable(name)
        }
        var out: [Paragraph] = []
        for case let p as XMLElement in nodes {
            let type = p.attribute(forName: "Type")?.stringValue ?? ""
            let text = ((try? p.nodes(forXPath: ".//Text")) ?? []).compactMap(\.stringValue).joined()
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let kind: Kind?
            switch type {
            case "Scene Heading": kind = .heading
            case "Action", "General", "Shot": kind = .action
            case "Character": kind = .character
            case "Parenthetical": kind = .parenthetical
            case "Dialogue": kind = .dialogue
            case "Transition": kind = .transition
            default: kind = nil       // cast list, outline, notes…
            }
            if let kind {
                out.append(Paragraph(kind: kind, text: text, number: p.attribute(forName: "Number")?.stringValue))
            }
        }
        return out
    }

    /// PDF: each line's left edge tells action, character and dialogue apart
    /// (screenplay margins), with the text rules as a fallback.
    static func pdfParagraphs(_ doc: PDFDocument) -> [Paragraph] {
        var lines: [(text: String, x: CGFloat)] = []
        for i in 0..<doc.pageCount {
            guard let page = doc.page(at: i), let string = page.string else { continue }
            let ns = string as NSString
            var location = 0
            for raw in string.components(separatedBy: "\n") {
                let range = NSRange(location: location, length: (raw as NSString).length)
                location += range.length + 1
                let text = raw.trimmingCharacters(in: .whitespaces)
                guard !text.isEmpty, range.location + range.length <= ns.length else {
                    lines.append(("", 0)); continue
                }
                let x = page.selection(for: range)?.bounds(for: page).minX ?? 0
                lines.append((text, x))
            }
            lines.append(("", 0))
        }
        // The action margin is the leftmost common left edge (dialogue-heavy
        // scripts have more dialogue lines than action, so not the most common).
        var counts: [Int: Int] = [:]
        let textLines = lines.filter { !$0.text.isEmpty }
        for l in textLines { counts[Int(l.x / 6), default: 0] += 1 }
        let common = counts.filter { $0.value >= max(3, textLines.count / 20) }.keys
        guard let actionBucket = common.min() ?? counts.max(by: { $0.value < $1.value })?.key else { return [] }
        let actionX = CGFloat(actionBucket * 6)

        var out: [Paragraph] = []
        var lastKind: Kind?
        for l in lines {
            if l.text.isEmpty { lastKind = lastKind == .character || lastKind == .parenthetical ? lastKind : nil; continue }
            if isPageNoise(l.text) { continue }
            let indent = l.x - actionX
            let kind: Kind
            if let h = headingMatch(l.text) {
                out.append(Paragraph(kind: .heading, text: h.heading, number: h.number)); lastKind = .heading; continue
            } else if isTransition(l.text) {
                kind = .transition
            } else if indent > 120, isCharacterCue(l.text) {
                kind = .character
            } else if indent > 30, l.text.hasPrefix("(") {
                kind = .parenthetical
            } else if indent > 30 {
                kind = .dialogue
            } else {
                kind = .action
            }
            // Wrapped lines continue the paragraph they belong to.
            if kind == lastKind, kind == .dialogue || kind == .action, var last = out.popLast() {
                last.text += " " + l.text
                out.append(last)
            } else {
                out.append(Paragraph(kind: kind, text: l.text))
            }
            lastKind = kind
        }
        return out
    }

    /// Fountain / plain text / Word: blank-line separated blocks and capitals.
    static func textParagraphs(_ text: String) -> [Paragraph] {
        var out: [Paragraph] = []
        let blocks = text.replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n\n")
        for block in blocks {
            var lines = block.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && !isPageNoise($0) }
            guard let first = lines.first else { continue }
            // Fountain forces a heading with a leading "." (".FLASHBACK").
            let forced = first.hasPrefix(".") && !first.hasPrefix("..")
            let headingText = forced ? String(first.dropFirst()) : first
            let forcedHeading: (number: String?, heading: String)? = forced ? (nil, headingText) : nil
            if let h = headingMatch(headingText) ?? forcedHeading {
                out.append(Paragraph(kind: .heading, text: h.heading, number: h.number))
                lines.removeFirst()
                if !lines.isEmpty { out.append(Paragraph(kind: .action, text: lines.joined(separator: " "))) }
            } else if isTransition(first), lines.count == 1 {
                out.append(Paragraph(kind: .transition, text: first))
            } else if lines.count >= 2, isCharacterCue(first.hasPrefix("@") ? String(first.dropFirst()) : first) {
                out.append(Paragraph(kind: .character, text: first.hasPrefix("@") ? String(first.dropFirst()) : first))
                var speech: [String] = []
                for l in lines.dropFirst() {
                    if l.hasPrefix("(") && l.hasSuffix(")") {
                        if !speech.isEmpty { out.append(Paragraph(kind: .dialogue, text: speech.joined(separator: " "))); speech = [] }
                        out.append(Paragraph(kind: .parenthetical, text: l))
                    } else { speech.append(l) }
                }
                if !speech.isEmpty { out.append(Paragraph(kind: .dialogue, text: speech.joined(separator: " "))) }
            } else {
                out.append(Paragraph(kind: .action, text: lines.joined(separator: " ")))
            }
        }
        return out
    }

    /// Paragraphs → numbered scenes with one line per action paragraph or speech.
    static func buildScenes(_ paragraphs: [Paragraph]) -> [ScriptScene] {
        var scenes: [ScriptScene] = []
        var index = 0
        var speaker: String?
        for p in paragraphs {
            switch p.kind {
            case .heading:
                let (number, heading) = splitNumber(p.text, explicit: p.number)
                let n = number ?? String(scenes.count + 1)
                scenes.append(ScriptScene(number: n, heading: heading, lines: []))
                speaker = nil
            case .character:
                speaker = cleanCharacter(p.text)
            case .parenthetical:
                continue
            case .dialogue:
                guard !scenes.isEmpty, let who = speaker else { continue }
                // One speech, even when Final Draft splits it around a parenthetical.
                if let last = scenes[scenes.count - 1].lines.last, last.character == who {
                    scenes[scenes.count - 1].lines[scenes[scenes.count - 1].lines.count - 1].text += " " + p.text
                } else {
                    scenes[scenes.count - 1].lines.append(ScriptLine(index: index, character: who, text: p.text))
                    index += 1
                }
            case .action, .transition:
                speaker = nil
                guard !scenes.isEmpty else { continue }
                if p.text.uppercased().contains("INTERCUT") { scenes[scenes.count - 1].intercut = true }
                if p.kind == .transition { continue }
                scenes[scenes.count - 1].lines.append(ScriptLine(index: index, character: nil, text: p.text))
                index += 1
            }
        }
        return scenes
    }

    // MARK: Screenplay text rules

    private static let headingRegex = try! NSRegularExpression(
        pattern: #"^\s*(?:([A-Z]?\d+[A-Z]?)[\.\)]?\s+)?((?:INT\.?\s*/\s*EXT|EXT\.?\s*/\s*INT|INT|EXT|I\s*/\s*E|EST)[\.\s].*?)(?:\s+([A-Z]?\d+[A-Z]?))?\s*$"#,
        options: [.caseInsensitive])

    /// "12 INT. KITCHEN - NIGHT 12" → ("12", "INT. KITCHEN - NIGHT").
    static func headingMatch(_ line: String) -> (number: String?, heading: String)? {
        let ns = line as NSString
        guard let m = headingRegex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { return nil }
        func group(_ i: Int) -> String? {
            let r = m.range(at: i)
            return r.location == NSNotFound ? nil : ns.substring(with: r)
        }
        guard let heading = group(2) else { return nil }
        // The INT./EXT. is capitalised; a sentence starting "Interior…" is not a heading.
        guard heading.prefix(3).allSatisfy({ $0.isUppercase || !$0.isLetter }) else { return nil }
        return (group(1) ?? group(3), heading.trimmingCharacters(in: .whitespaces))
    }

    /// Scene number from an explicit attribute or "1. INT. …".
    static func splitNumber(_ text: String, explicit: String?) -> (String?, String) {
        if let explicit, !explicit.isEmpty { return (explicit, text) }
        if let h = headingMatch(text) { return (h.number, h.heading) }
        return (nil, text)
    }

    static func isCharacterCue(_ line: String) -> Bool {
        let base = line.replacingOccurrences(of: #"\(.*?\)"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        guard !base.isEmpty, base.count <= 38, base.contains(where: \.isLetter),
              base == base.uppercased(), !base.hasSuffix(":"), headingMatch(base) == nil,
              !base.hasSuffix("."), !["THE END", "CONTINUED", "MORE"].contains(base) else { return false }
        return base.allSatisfy { $0.isLetter || $0.isNumber || " .'’-&".contains($0) }
    }

    static func isTransition(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        return t == t.uppercased() && (t.hasSuffix("TO:") || t.hasPrefix("FADE ") || t == "INTERCUT" || t.hasPrefix("INTERCUT"))
    }

    /// Page numbers, (MORE), (CONT'D) headers.
    static func isPageNoise(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        if t.range(of: #"^\d+\.?$"#, options: .regularExpression) != nil { return true }
        return ["(MORE)", "(CONTINUED)", "CONTINUED:", "(CONT'D)"].contains(t.uppercased())
    }

    /// "KAT (V.O.)" / "KAT (CONT'D)" → "KAT".
    static func cleanCharacter(_ text: String) -> String {
        text.replacingOccurrences(of: #"\(.*?\)"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces).uppercased()
    }

    // MARK: Shot list

    static func readShotList(_ url: URL) throws -> ShotList {
        let name = url.lastPathComponent
        let ext = url.pathExtension.lowercased()
        var entries: [ShotListEntry] = []
        switch ext {
        case "xlsx":
            guard let sheets = xlsxSheets(url) else { throw ScriptImportError.unreadable(name) }
            // The sheet whose header looks most like a shot list.
            entries = sheets.map { entriesFromTable($0) }.max { $0.count < $1.count } ?? []
        case "csv", "tsv":
            guard let text = try? String(contentsOf: url, encoding: .utf8) ?? String(contentsOf: url, encoding: .isoLatin1)
            else { throw ScriptImportError.unreadable(name) }
            entries = entriesFromTable(csvRows(text, separator: ext == "tsv" ? "\t" : ","))
        case "pdf":
            guard let doc = PDFDocument(url: url) else { throw ScriptImportError.unreadable(name) }
            entries = entriesFromLines((0..<doc.pageCount).compactMap { doc.page(at: $0)?.string }.joined(separator: "\n"))
        default:
            guard let text = plainText(url) else { throw ScriptImportError.unreadable(name) }
            let table = csvRows(text, separator: text.contains("\t") ? "\t" : ",")
            entries = entriesFromTable(table)
            if entries.isEmpty { entries = entriesFromLines(text) }
        }
        // One entry per code (later duplicates are usually notes rows).
        var seen = Set<String>()
        entries = entries.filter { seen.insert($0.code).inserted }
        guard !entries.isEmpty else { throw ScriptImportError.noShots(name) }
        return ShotList(sourceName: name, importedAt: Date(), entries: entries)
    }

    /// Header names → columns. Works on any table (xlsx, csv).
    static func entriesFromTable(_ rows: [[String]]) -> [ShotListEntry] {
        // Header cells are short labels; a title row ("MORE OR LESS | Shot List") isn't a header.
        func find(_ header: [String], _ keys: [String]) -> Int? {
            header.firstIndex { h in
                let l = h.lowercased().trimmingCharacters(in: .whitespaces)
                return l.count <= 24 && keys.contains { l == $0 || l.hasPrefix($0 + " ") || l.hasPrefix($0 + "/") || l.contains($0) }
            }
        }
        // The header is the row naming a shot column and the most other known columns.
        let known = [["scene"], ["size", "framing", "shot type"], ["what we see", "description", "desc"], ["line", "cue"]]
        let candidates = rows.prefix(15).enumerated().compactMap { i, h -> (Int, Int)? in
            guard find(h, ["shot #", "shot no", "shot", "setup", "slate"]) != nil else { return nil }
            return (i, known.filter { find(h, $0) != nil }.count)
        }.sorted { $0.1 > $1.1 }
        for (hi, _) in candidates {
            let header = rows[hi]
            guard let codeCol = find(header, ["shot #", "shot no", "shot", "setup", "slate"]) else { continue }
            let sceneCol = (find(header, ["scene"]) ?? header.firstIndex { $0.lowercased() == "sc" || $0.lowercased() == "sc." })
                .flatMap { $0 == codeCol ? nil : $0 }
            let sizeCol = find(header, ["size", "framing", "shot type", "type"]).flatMap { $0 == codeCol ? nil : $0 }
            let descCol = find(header, ["what we see", "description", "desc", "subject", "action", "content"])
            let cueCol = find(header, ["line", "cue", "dialogue"])
            let moveCol = find(header, ["movement", "camera move", "move"])
            var out: [ShotListEntry] = []
            for row in rows.dropFirst(hi + 1) {
                func cell(_ i: Int?) -> String? {
                    guard let i, i < row.count else { return nil }
                    let v = row[i].trimmingCharacters(in: .whitespacesAndNewlines)
                    return v.isEmpty ? nil : v
                }
                guard let raw = cell(codeCol) else { continue }
                let scene = cell(sceneCol)
                guard let code = normalizedCode(raw, scene: scene) else { continue }
                var desc = cell(descCol)
                if let move = cell(moveCol) { desc = [desc, "Camera: \(move)"].compactMap { $0 }.joined(separator: ". ") }
                out.append(ShotListEntry(code: code, scene: scene, size: cell(sizeCol), description: desc, cue: cell(cueCol)))
            }
            if out.count >= 2 { return out }
        }
        return []
    }

    /// Lines like "1B  MCU Jai — laptop light on his face".
    static func entriesFromLines(_ text: String) -> [ShotListEntry] {
        let re = try! NSRegularExpression(pattern: #"^\s*([A-Z]?\d{1,3}[A-Z]{1,2}\d?)[\s\.\):\-–|]+(.+)$"#)
        let sizeRe = try! NSRegularExpression(pattern: #"\b(EWS|ECU|MCU|MWS|WS|MS|CU|OTS|POV|INSERT|TWO[- ]SHOT|2[- ]SHOT)\b"#,
                                              options: [.caseInsensitive])
        var out: [ShotListEntry] = []
        for line in text.components(separatedBy: .newlines) {
            let ns = line as NSString
            guard let m = re.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { continue }
            let rest = ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces)
            let size = sizeRe.firstMatch(in: rest, range: NSRange(location: 0, length: (rest as NSString).length))
                .map { (rest as NSString).substring(with: $0.range).uppercased() }
            out.append(ShotListEntry(code: ns.substring(with: m.range(at: 1)).uppercased(), scene: nil,
                                     size: size, description: rest, cue: nil))
        }
        return out
    }

    /// "1b" → "1B"; shot "3" in scene "12" → "12C" (slates letter their setups).
    static func normalizedCode(_ raw: String, scene: String?) -> String? {
        let t = raw.uppercased().replacingOccurrences(of: " ", with: "")
        if t.range(of: #"^[A-Z]?\d{1,3}[A-Z]{1,3}\d?$"#, options: .regularExpression) != nil { return t }
        if let n = Int(t), n > 0, n <= 26,
           let sceneNumber = scene?.split(separator: " ").first.map(String.init)?.uppercased(),
           sceneNumber.range(of: #"^[A-Z]?\d{1,3}[A-Z]?$"#, options: .regularExpression) != nil {
            return sceneNumber + String(UnicodeScalar(64 + n)!)
        }
        return nil
    }

    // MARK: File helpers

    /// Screenplays and shot lists come from other people. Never resolve
    /// external entities: a crafted file could otherwise pull any local file
    /// the user can read into the script (and from there into a Claude request
    /// or an export).
    static let safeXML: XMLNode.Options = [.nodeLoadExternalEntitiesNever]

    /// Plain text for .txt / .fountain, or via macOS `textutil` for Word, RTF, Pages-exported docs.
    static func plainText(_ url: URL) -> String? {
        let ext = url.pathExtension.lowercased()
        if ["txt", "fountain", "spmd", "text", "md", "csv", "tsv"].contains(ext) {
            return (try? String(contentsOf: url, encoding: .utf8)) ?? (try? String(contentsOf: url, encoding: .isoLatin1))
        }
        guard let data = run("/usr/bin/textutil", ["-convert", "txt", "-stdout", url.path]) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Every worksheet of an .xlsx as rows of cell strings.
    static func xlsxSheets(_ url: URL) -> [[[String]]]? {
        guard let listing = run("/usr/bin/unzip", ["-Z1", url.path]).flatMap({ String(data: $0, encoding: .utf8) })
        else { return nil }
        let members = listing.split(separator: "\n").map(String.init)
        var shared: [String] = []
        if members.contains("xl/sharedStrings.xml"),
           let data = run("/usr/bin/unzip", ["-p", url.path, "xl/sharedStrings.xml"]),
           let doc = try? XMLDocument(data: data, options: ScriptImport.safeXML),
           let items = try? doc.nodes(forXPath: "//*[local-name()='si']") {
            shared = items.map { si in
                ((try? si.nodes(forXPath: ".//*[local-name()='t']")) ?? []).compactMap(\.stringValue).joined()
            }
        }
        let sheetNames = members.filter { $0.hasPrefix("xl/worksheets/sheet") && $0.hasSuffix(".xml") }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        var sheets: [[[String]]] = []
        for member in sheetNames {
            guard let data = run("/usr/bin/unzip", ["-p", url.path, member]),
                  let doc = try? XMLDocument(data: data, options: ScriptImport.safeXML),
                  let rowNodes = try? doc.nodes(forXPath: "//*[local-name()='row']") else { continue }
            var rows: [[String]] = []
            for case let row as XMLElement in rowNodes {
                var cells: [String] = []
                for case let c as XMLElement in (row.children ?? []) where c.localName == "c" {
                    let ref = c.attribute(forName: "r")?.stringValue ?? ""
                    let col = columnIndex(ref)
                    let type = c.attribute(forName: "t")?.stringValue
                    var value = ""
                    if type == "inlineStr" {
                        value = ((try? c.nodes(forXPath: ".//*[local-name()='t']")) ?? []).compactMap(\.stringValue).joined()
                    } else if let v = (c.children ?? []).first(where: { $0.localName == "v" })?.stringValue {
                        value = type == "s" ? (Int(v).flatMap { $0 < shared.count ? shared[$0] : nil } ?? "") : v
                    }
                    while cells.count < col { cells.append("") }
                    cells.append(value)
                }
                rows.append(cells)
            }
            sheets.append(rows)
        }
        return sheets
    }

    /// "C12" → 2.
    static func columnIndex(_ ref: String) -> Int {
        var n = 0
        for ch in ref.uppercased() {
            guard let a = ch.asciiValue, a >= 65, a <= 90 else { break }
            n = n * 26 + Int(a - 64)
        }
        return max(0, n - 1)
    }

    /// Minimal CSV with quotes.
    static func csvRows(_ text: String, separator: Character) -> [[String]] {
        var rows: [[String]] = [], row: [String] = [], field = "", quoted = false
        var it = Array(text).makeIterator()
        var pending: Character? = nil
        while let ch = pending ?? it.next() {
            pending = nil
            if quoted {
                if ch == "\"" {
                    if let next = it.next() {
                        if next == "\"" { field.append("\"") } else { quoted = false; pending = next }
                    } else { quoted = false }
                } else { field.append(ch) }
            } else if ch == "\"" { quoted = true }
            else if ch == separator { row.append(field); field = "" }
            else if ch == "\n" || ch == "\r\n" || ch == "\r" { row.append(field); rows.append(row); row = []; field = "" }
            else { field.append(ch) }
        }
        if !field.isEmpty || !row.isEmpty { row.append(field); rows.append(row) }
        return rows
    }

    /// Run a system tool on a file someone else made. Output is capped (a zip
    /// bomb disguised as .xlsx can't fill memory) and the tool is stopped if it
    /// runs too long (a malformed document can't hang the app).
    private static func run(_ tool: String, _ args: [String],
                            maxBytes: Int = 32 << 20, timeout: TimeInterval = 20) -> Data? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let deadline = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: deadline)
        defer { deadline.cancel() }

        var data = Data()
        let reader = out.fileHandleForReading
        while true {
            let chunk = reader.availableData          // blocks until data or EOF
            if chunk.isEmpty { break }
            data.append(chunk)
            if data.count > maxBytes {
                p.terminate()
                return nil
            }
        }
        p.waitUntilExit()
        return p.terminationStatus == 0 && p.terminationReason == .exit ? data : nil
    }
}
