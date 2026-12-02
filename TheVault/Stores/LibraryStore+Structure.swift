//
//  LibraryStore+Structure.swift
//  The Vault
//
//  "Structure from Script": attach a script (and, optionally, a shot list),
//  read each setup's dialogue and framing on this Mac, suggest a structure
//  with plain rules, optionally let Claude refine it, and write it into the
//  Sketch. Setups only — each is filled with its circled take (or the latest).
//

import Foundation
import Speech

extension LibraryStore {

    // MARK: Script & shot list

    func importScript(_ url: URL, into projectID: UUID) throws {
        let script = try ScriptImport.readScript(url)
        updateProject(projectID, undo: "Add Script") { $0.script = script; $0.structurePlan = nil }
    }

    func importShotList(_ url: URL, into projectID: UUID) throws {
        let list = try ScriptImport.readShotList(url)
        updateProject(projectID, undo: "Add Shot List") { $0.shotList = list; $0.structurePlan = nil }
    }

    func removeScript(_ projectID: UUID) {
        updateProject(projectID, undo: "Remove Script") { $0.script = nil; $0.structurePlan = nil }
    }

    func removeShotList(_ projectID: UUID) {
        updateProject(projectID, undo: "Remove Shot List") { $0.shotList = nil; $0.structurePlan = nil }
    }

    // MARK: Setups

    /// "1B" for its takes; inserts and no-slate clips are setups of their own.
    nonisolated static func setupCode(_ item: MediaItem) -> String? {
        if item.isRoomTone { return nil }
        if let ins = item.insert { return "\(ins.scene) INS \(ins.name.isEmpty ? item.filename : ins.name)" }
        if let st = item.effectiveSceneTake, item.effectiveSlateStatus != .noSlate { return st.scene }
        return "NS \((item.filename as NSString).deletingPathExtension)"
    }

    /// Clips by setup (NG takes left out), each in take order.
    func setupClips(_ projectID: UUID) -> [String: [MediaItem]] {
        let clips = items(inProject: projectID).filter { $0.kind == .video && !$0.isNG }
        var out: [String: [MediaItem]] = [:]
        for c in sortedBySceneTake(clips) {
            if let code = Self.setupCode(c) { out[code, default: []].append(c) }
        }
        return out
    }

    /// The take whose dialogue stands for the setup: one already read, else the longest.
    func representative(_ clips: [MediaItem]) -> MediaItem? {
        clips.first { $0.footageReading?.version == FootageReading.currentVersion }
            ?? clips.max { ($0.duration ?? 0) < ($1.duration ?? 0) }
    }

    func filmSetups(_ projectID: UUID) -> [FilmSetup] {
        let entries = Dictionary(project(projectID)?.shotList?.entries.map { ($0.code.uppercased(), $0) } ?? [],
                                 uniquingKeysWith: { a, _ in a })
        return setupClips(projectID).compactMap { code, clips -> FilmSetup? in
            guard let rep = representative(clips) else { return nil }
            let kind: FilmSetup.Kind = rep.isInsert ? .insert : (code.hasPrefix("NS ") ? .noSlate : .take)
            let sizes = clips.compactMap(\.shotSize)
            let label: String
            switch kind {
            case .take: label = code
            case .insert: label = rep.insert.map { "\($0.scene) Insert — \($0.name)" } ?? code
            case .noSlate: label = "No Slate — \(rep.shotDescription ?? rep.filename)"
            }
            return FilmSetup(code: code, kind: kind,
                             slateScene: kind == .insert ? rep.insert?.scene : (kind == .take ? code : nil),
                             label: label, takeCount: clips.count,
                             shotSize: sizes.isEmpty ? nil : sizes.max { a, b in sizes.filter { $0 == a }.count < sizes.filter { $0 == b }.count },
                             name: kind == .insert ? rep.insert?.name : rep.shotDescription,
                             shotList: kind == .take ? entries[code.uppercased()] : nil,
                             reading: rep.footageReading, seconds: rep.duration ?? 0)
        }
        .sorted { $0.code.localizedStandardCompare($1.code) == .orderedAscending }
    }

    /// Representative takes not yet read (or read by an older reader).
    func setupsNeedingReading(_ projectID: UUID) -> [MediaItem] {
        let available = Set(sources.filter(\.isAvailable).map(\.id))
        return setupClips(projectID).values.compactMap { representative($0) }
            .filter { $0.footageReading?.version != FootageReading.currentVersion && available.contains($0.sourceID) }
    }

    // MARK: Reading the footage (on-device)

    func readSetupDialogue(_ projectID: UUID) {
        guard !isReadingDialogue else { return }
        let targets = setupsNeedingReading(projectID).sorted { $0.filename < $1.filename }
        guard !targets.isEmpty else { return }
        let names = project(projectID)?.script?.characters ?? []
        isReadingDialogue = true
        cancelDialogueReading = false
        dialogueProgress = 0
        structureError = nil
        structureNotice = nil
        dialogueStatusText = "Preparing to listen…"
        // Whisper (on this Mac) hears dialogue best; the first read fetches its model.
        let useWhisper = WhisperModelManager.shared.ensureDownloaded()
        let begin: (SFSpeechRecognizerAuthorizationStatus) -> Void = { status in
            Task { @MainActor in
                if useWhisper {
                    // Whisper is ready: nothing to say.
                } else if status != .authorized {
                    self.structureNotice = "Speech recognition is off, so only framing is read until the Whisper "
                        + "speech model finishes downloading (Settings ▸ Analysis)."
                } else if !SlateDetector.onDeviceSpeechReady {
                    self.structureNotice = "On-device speech isn't available on this Mac, so only framing is read "
                        + "(audio is never sent off your Mac)."
                }
                Task.detached(priority: .utility) { [weak self] in
                    for (i, item) in targets.enumerated() {
                        if await MainActor.run(body: { self?.cancelDialogueReading ?? true }) { break }
                        await MainActor.run {
                            self?.dialogueStatusText = "Listening to \(Self.setupCode(item) ?? item.filename) (\(i + 1) of \(targets.count))…"
                        }
                        let reading = FootageReader.read(item, names: names)
                        await MainActor.run {
                            if let reading { self?.setItems([item.id]) { $0.footageReading = reading } }
                            self?.dialogueProgress = Double(i + 1) / Double(targets.count)
                        }
                    }
                    await MainActor.run {
                        self?.isReadingDialogue = false
                        self?.dialogueStatusText = ""
                        self?.suggestStructure(projectID)
                    }
                }
            }
        }
        if useWhisper { begin(.authorized) } else { SFSpeechRecognizer.requestAuthorization(begin) }
    }

    // MARK: Suggesting

    /// Free, on-device rules. Replaces any earlier suggestion.
    func suggestStructure(_ projectID: UUID) {
        guard let project = project(projectID) else { return }
        let plan = ScriptAligner.suggest(setups: filmSetups(projectID), script: project.script, shotList: project.shotList)
        updateProject(projectID) { $0.structurePlan = plan }
    }

    /// The request the AI would get, and its rough cost.
    func structurePrompt(_ projectID: UUID) -> String? {
        guard let project = project(projectID) else { return nil }
        let raw = filmSetups(projectID)
        let draft = project.structurePlan ?? ScriptAligner.suggest(setups: raw, script: project.script, shotList: project.shotList)
        let setups = ScriptAligner.reconcile(raw, shotList: project.shotList, script: project.script).setups
        return AIStructurer.prompt(script: project.script, setups: setups,
                                       placements: ScriptAligner.place(setups, script: project.script), draft: draft)
    }

    /// Rough cost with `model`, or nil when its price isn't known.
    func structureEstimate(_ projectID: UUID, model: String, frames: Bool) -> Double? {
        let chars = structurePrompt(projectID)?.count ?? 0
        return AIStructurer.estimate(model: model, promptCharacters: chars, frames: frames ? setupClips(projectID).count : 0)
    }

    func refineStructure(_ projectID: UUID, ai: AIConfig, frames: Bool) {
        guard !isRefiningStructure, let prompt = structurePrompt(projectID) else { return }
        let reps = setupClips(projectID).compactMap { code, clips in representative(clips).map { (code, $0) } }
            .sorted { $0.0.localizedStandardCompare($1.0) == .orderedAscending }
        let known = Set(reps.map(\.0))
        isRefiningStructure = true
        structureError = nil
        structureNotice = nil
        Task.detached(priority: .userInitiated) { [weak self] in
            let images = frames ? reps.compactMap { code, item in AIStructurer.frame(for: item).map { (code, $0) } } : []
            do {
                var result = try await AIStructurer.refine(prompt: prompt, frames: images, ai: ai)
                // Only setups that exist; anything else the model invented is dropped and said so.
                let invented = Self.dropUnknownSetups(&result.plan, known: known)
                await MainActor.run {
                    self?.updateProject(projectID) { $0.structurePlan = result.plan }
                    var notice = "\(ai.provider.shortName) refined the structure"
                        + (result.costUSD.map { String(format: " (about $%.2f).", $0) } ?? ".")
                    if invented > 0 { notice += " \(invented) unknown setup reference\(invented == 1 ? " was" : "s were") ignored." }
                    self?.structureNotice = notice
                    self?.isRefiningStructure = false
                }
            } catch {
                await MainActor.run {
                    self?.structureError = error.localizedDescription
                    self?.isRefiningStructure = false
                }
            }
        }
    }

    nonisolated static func dropUnknownSetups(_ plan: inout StructurePlan, known: Set<String>) -> Int {
        var dropped = 0
        for si in plan.sections.indices {
            plan.sections[si].blocks = plan.sections[si].blocks.compactMap { b in
                switch b {
                case .shot(let s):
                    if known.contains(s.setup) { return b }
                    dropped += 1; return nil
                case .group(let t, let shots):
                    let ok = shots.filter { known.contains($0.setup) }
                    dropped += shots.count - ok.count
                    return ok.isEmpty ? nil : .group(title: t, shots: ok)
                case .card: return b
                }
            }
        }
        plan.unplaced = plan.unplaced.filter { known.contains($0) }
        return dropped
    }

    // MARK: Applying

    /// The clip a setup stands for in the Sketch: its circled take, else the
    /// latest. With `circledOnly`, a slated setup with no circled take gets
    /// nothing (inserts and unslated clips aren't circled, so they keep theirs).
    func takeForSetup(_ clips: [MediaItem], circledOnly: Bool = false) -> MediaItem? {
        if let circled = clips.last(where: { $0.isCircled == true }) { return circled }
        if circledOnly, clips.contains(where: { $0.effectiveSlateStatus == .detected && !$0.isInsert }) { return nil }
        return clips.last
    }

    /// Writes the plan into the Sketch (undoable). `replace` starts the Sketch
    /// over; otherwise the new sections go on top of what's there.
    func applyStructure(_ projectID: UUID, replace: Bool, circledOnly: Bool = false) {
        guard let plan = project(projectID)?.structurePlan else { return }
        let takes = setupClips(projectID).compactMapValues { takeForSetup($0, circledOnly: circledOnly)?.id }
        func block(_ shot: StructurePlan.Shot) -> SketchBlock? {
            takes[shot.setup].map { SketchBlock(kind: .clip($0), note: shot.cue) }
        }
        var sections: [SketchSection] = plan.sections.map { s in
            SketchSection(title: s.title, blocks: s.blocks.compactMap { b in
                switch b {
                case .shot(let shot): return block(shot)
                case .group(let title, let shots):
                    let members = shots.compactMap(block)
                    return members.isEmpty ? nil : SketchBlock(kind: .group(SketchGroup(title: title, blocks: members)))
                case .card(let text): return SketchBlock(kind: .card(text))
                }
            })
        }
        // Circled only: a section none of whose shots has a pick yet is left out.
        if circledOnly { sections.removeAll { !$0.blocks.contains { $0.cardText == nil } } }
        mutateSketch(projectID) { sketch in
            sketch.sections = replace ? sections : sections + sketch.sections
        }
    }
}
