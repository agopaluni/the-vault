//
//  SelectsView.swift
//  The Vault
//
//  Step 3 of a film: Selects. One scene at a time, its takes in a row under a
//  big player. Every take plays from its clap, so performances line up when
//  you step from one to the next, and Compare plays two side by side, started
//  together from their claps. Circle the keeper, mark the misses NG, move on.
//
//  Circling here is the same circle as everywhere else (Keeper): the Sketch
//  fills each setup with it and the hand-off marks it. Files aren't touched.
//
//  Keys: ←/→ take · ↑/↓ scene · Space play · R back to the clap · C circle ·
//  X NG · A compare · ↩ circle and go to the next scene without a pick.
//

import SwiftUI
import AppKit
import AVKit
import Combine

struct SelectsView: View {
    @EnvironmentObject private var store: LibraryStore
    @ObservedObject private var accessEpoch = AccessEpoch.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let projectID: UUID
    let openLog: () -> Void

    @StateObject private var playback = SelectsPlayback()
    @AppStorage("selects.playFrom") private var playFromRaw = PlayFrom.clap.rawValue
    @State private var sceneID: String?
    @State private var takeID: UUID?
    /// The take pinned on the left while comparing ("A").
    @State private var compareID: UUID?
    @State private var editing: SlateEditRequest?

    private var playFrom: PlayFrom { PlayFrom(rawValue: playFromRaw) ?? .clap }

    // MARK: Model

    struct SceneGroup: Identifiable {
        let scene: String
        var takes: [MediaItem]
        var id: String { scene }
        var circled: [MediaItem] { takes.filter { $0.isCircled == true } }
        var isPicked: Bool { !circled.isEmpty }
        /// A scene of only inserts has no takes to choose between.
        var needsPick: Bool { takeCount > 0 && !isPicked }
        var takeCount: Int { takes.filter { !$0.isInsert }.count }
        var insertCount: Int { takes.count - takeCount }
        var location: String? {
            let locs = Set(takes.compactMap(\.filmLocation))
            return locs.count == 1 ? locs.first : (locs.count > 1 ? "\(locs.count) locations" : nil)
        }
    }

    private struct Model {
        var scenes: [SceneGroup] = []
        /// Video clips not yet named (unread, or waiting for a check in Log).
        var waiting = 0
        var hasVideo = false
        var toPick: Int { scenes.filter(\.needsPick).count }
        var pickable: Int { scenes.filter { $0.takeCount > 0 }.count }
    }

    private func makeModel() -> Model {
        var m = Model()
        var named: [MediaItem] = []
        for v in store.items(inProject: projectID) where v.kind == .video {
            m.hasVideo = true
            switch v.effectiveSlateStatus {
            case .detected? where v.effectiveSceneTake != nil: named.append(v)
            case .insert?: named.append(v)
            case .needsReview?, nil: m.waiting += 1
            default: break   // room tone, no slate: nothing to choose between
            }
        }
        for item in store.sortedBySceneTake(named) {
            guard let scene = item.effectiveScene else { continue }
            if m.scenes.last?.scene == scene { m.scenes[m.scenes.count - 1].takes.append(item) }
            else { m.scenes.append(SceneGroup(scene: scene, takes: [item])) }
        }
        return m
    }

    /// The scene on screen: the one chosen, else the first without a pick.
    private func currentScene(_ m: Model) -> SceneGroup? {
        m.scenes.first { $0.scene == sceneID } ?? m.scenes.first(where: \.needsPick) ?? m.scenes.first
    }

    /// The take on screen: the one chosen, else the scene's pick, else its first.
    private func currentTake(_ s: SceneGroup?) -> MediaItem? {
        guard let s else { return nil }
        return s.takes.first { $0.id == takeID } ?? s.circled.first ?? s.takes.first
    }

    // MARK: Body

    var body: some View {
        let m = makeModel()
        let scene = currentScene(m)
        let take = currentTake(scene)
        let pinned = compareID.flatMap { id in scene?.takes.first { $0.id == id } }
        VStack(spacing: 0) {
            contextBar(m)
            if m.waiting > 0, !m.scenes.isEmpty {
                NoticeLine(text: "\(m.waiting) clip\(m.waiting == 1 ? " isn't" : "s aren't") named yet. "
                           + "Check \(m.waiting == 1 ? "it" : "them") in Log and \(m.waiting == 1 ? "it joins its" : "they join their") scene here.",
                           dot: Theme.warning) {
                    Button("Go to Log") { openLog() }.buttonStyle(.quiet)
                }
            }
            if let scene, let take {
                HStack(spacing: 0) {
                    sceneRail(m, current: scene.scene)
                    Rectangle().fill(Theme.stroke).frame(width: 1)
                    stage(m, scene: scene, take: take, pinned: pinned)
                }
                .background(keys(m, scene: scene, take: take, comparing: pinned != nil))
            } else {
                emptyState(m)
            }
        }
        .background(Theme.background)
        .stepActions { actions(m, scene: scene, take: take, comparing: pinned != nil) }
        .focusedSceneValue(\.logCommands, logCommands(take))
        .task(id: loadKey(take, pinned)) { load(take, pinned) }
        .onAppear { store.detailItemID = nil }
        .onDisappear { playback.stop() }
        .sheet(item: $editing) { request in
            SlateEditSheet(item: request.item, projectID: projectID, initialKind: request.kind) { override in
                store.setSlateOverride(override, for: [request.item.id])
            }
            .environmentObject(store)
        }
    }

    // MARK: Playback

    private func startTime(_ item: MediaItem) -> Double {
        guard let clap = item.slate?.clapTime else { return 0 }
        switch playFrom {
        case .slate: return max(0, clap - 1.5)
        case .clap: return clap
        case .head: return 0
        }
    }

    private func isOnline(_ item: MediaItem) -> Bool {
        store.source(item.sourceID)?.isAvailable != false
    }

    private func loadKey(_ take: MediaItem?, _ pinned: MediaItem?) -> String {
        [take?.id.uuidString ?? "-", pinned?.id.uuidString ?? "-", playFromRaw, "\(accessEpoch.value)"]
            .joined(separator: "|")
    }

    private func load(_ take: MediaItem?, _ pinned: MediaItem?) {
        guard let take else { playback.stop(); return }
        if store.selection != [take.id] { store.selection = [take.id] }
        let a = pinned.flatMap { $0.id == take.id ? nil : $0 }
        playback.show(b: isOnline(take) ? take : nil, start: startTime(take),
                      a: a.flatMap { isOnline($0) ? $0 : nil }, start: a.map(startTime) ?? 0)
    }

    // MARK: Navigation and rating

    private func select(_ scene: SceneGroup) {
        guard scene.scene != sceneID else { return }
        sceneID = scene.scene
        takeID = (scene.circled.first ?? scene.takes.first)?.id
        compareID = nil
    }

    /// What's on screen now. Every action reads this when it runs, not what
    /// was on screen when its button was drawn: the header's buttons (and
    /// their shortcuts) can outlive the render that made them.
    private func live() -> (m: Model, scene: SceneGroup, take: MediaItem)? {
        let m = makeModel()
        guard let scene = currentScene(m), let take = currentTake(scene) else { return nil }
        return (m, scene, take)
    }

    private func stepTake(_ delta: Int) {
        guard let (_, scene, take) = live(),
              let i = scene.takes.firstIndex(where: { $0.id == take.id }),
              scene.takes.indices.contains(i + delta) else { return }
        sceneID = scene.scene
        takeID = scene.takes[i + delta].id
    }

    private func stepScene(_ delta: Int) {
        guard let (m, scene, _) = live(),
              let i = m.scenes.firstIndex(where: { $0.scene == scene.scene }),
              m.scenes.indices.contains(i + delta) else { return }
        select(m.scenes[i + delta])
    }

    private func toggleCircle() {
        guard let take = live()?.take else { return }
        store.setKeeper(take.isCircled == true ? .usable : .circled, for: [take.id])
    }

    private func toggleNG() {
        guard let take = live()?.take else { return }
        store.setKeeper(take.isNG ? .usable : .ng, for: [take.id])
    }

    /// ↩: circle this take, then on to the next scene that still needs a pick.
    private func circleAndNext() {
        guard let (m, scene, take) = live() else { return }
        if take.isCircled != true { store.setKeeper(.circled, for: [take.id]) }
        guard let i = m.scenes.firstIndex(where: { $0.scene == scene.scene }) else { return }
        let after = Array(m.scenes[(i + 1)...]) + Array(m.scenes[..<i])
        if let next = after.first(where: \.needsPick) { select(next) }
        else if m.scenes.indices.contains(i + 1) { select(m.scenes[i + 1]) }
    }

    /// A: pin this take on the left and move to the next one to compare it with.
    private func toggleCompare() {
        guard let (_, scene, take) = live() else { return }
        if compareID.map({ id in scene.takes.contains { $0.id == id } }) == true { compareID = nil; return }
        guard scene.takes.count > 1, let i = scene.takes.firstIndex(where: { $0.id == take.id }) else { return }
        compareID = take.id
        sceneID = scene.scene
        takeID = scene.takes[scene.takes.indices.contains(i + 1) ? i + 1 : i - 1].id
    }

    // MARK: Header buttons

    @ViewBuilder
    private func actions(_ m: Model, scene: SceneGroup?, take: MediaItem?, comparing: Bool) -> some View {
        if let scene, let take {
            Tray {
                KeyButton(comparing ? "Stop Comparing" : "Compare", shortcut: Shortcut("a", []),
                          help: comparing ? "Back to one player (A or ⎋)"
                                          : "Play this take beside another, both from the clap (A)") {
                    toggleCompare()
                }
                .disabled(scene.takes.count < 2)
                let isLast = m.scenes.last?.scene == scene.scene
                let othersToPick = m.scenes.contains { $0.needsPick && $0.scene != scene.scene }
                KeyButton(othersToPick || !isLast ? "Circle & Next Scene" : "Circle \(takeName(take))",
                          shortcut: Shortcut(.return, []), role: .primary,
                          help: "Circle \(takeName(take)) and go to the next scene without a circled take (↩)") {
                    circleAndNext()
                }
            }
        }
    }

    // MARK: Context line

    private func contextBar(_ m: Model) -> some View {
        ContextBar {
            Group {
                if m.scenes.isEmpty {
                    Text("No scenes yet")
                } else if m.toPick == 0 {
                    Text("\(m.scenes.count) scene\(m.scenes.count == 1 ? "" : "s") · all picked")
                } else {
                    Text("\(m.scenes.count) scene\(m.scenes.count == 1 ? "" : "s") · "
                         + "\(m.pickable - m.toPick) picked · \(m.toPick) to pick")
                }
            }
            .monospacedDigit()
            .lineLimit(1)
        } trailing: {
            TextMenu(title: "Play from: \(playFrom.title)",
                     help: "Where each take starts playing. From the clap lines up performances across takes.") {
                ForEach(PlayFrom.allCases) { option in
                    Button {
                        playFromRaw = option.rawValue
                    } label: {
                        if option == playFrom { Label(option.menuTitle, systemImage: "checkmark") }
                        else { Text(option.menuTitle) }
                    }
                }
            }
        }
    }

    // MARK: Scene rail

    private func sceneRail(_ m: Model, current: String) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(m.scenes) { s in
                        SceneRailRow(scene: s, selected: s.scene == current) { select(s) }
                            .id(s.scene)
                    }
                }
                .padding(8)
            }
            .frame(width: 216)
            .onChange(of: current) { id in
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) { proxy.scrollTo(id) }
            }
        }
    }

    // MARK: Stage — the player(s), the transport, the takes

    private func stage(_ m: Model, scene: SceneGroup, take: MediaItem, pinned: MediaItem?) -> some View {
        let comparing = pinned != nil && pinned?.id != take.id
        return VStack(spacing: 0) {
            stageHeader(m, scene: scene)
            HStack(spacing: 12) {
                if comparing, let pinned {
                    playerPane(pinned, player: playback.a, badge: "A", hearing: playback.hearA,
                               onHear: { playback.hearA = true })
                }
                playerPane(take, player: playback.b, badge: comparing ? "B" : nil,
                           hearing: !comparing || !playback.hearA,
                           onHear: comparing ? { playback.hearA = false } : nil)
            }
            .padding(.horizontal, 16)
            .frame(maxHeight: .infinity)
            transport(take: take)
            takeStrip(scene, current: take, pinned: comparing ? pinned : nil)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func stageHeader(_ m: Model, scene: SceneGroup) -> some View {
        let parts = [(scene.takeCount, "take"), (scene.insertCount, "insert")]
            .filter { $0.0 > 0 }.map { "\($0.0) \($0.1)\($0.0 == 1 ? "" : "s")" }
        let index = (m.scenes.firstIndex { $0.scene == scene.scene } ?? 0) + 1
        return HStack(spacing: 10) {
            Circle().fill(Color(hex: SceneColor.hex(for: scene.scene)) ?? Theme.offline)
                .frame(width: 8, height: 8).accessibilityHidden(true)
            Text("Scene \(scene.scene)").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.textPrimary)
            if let loc = scene.location { Text(loc).font(.system(size: 12)).foregroundStyle(Theme.textTertiary) }
            Text(parts.joined(separator: " · ")).font(.system(size: 12)).foregroundStyle(Theme.textTertiary)
            Spacer()
            Text("\(index) of \(m.scenes.count)")
                .font(.system(size: 12).monospacedDigit()).foregroundStyle(Theme.textTertiary)
        }
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 10)
        .accessibilityElement(children: .combine)
    }

    private func playerPane(_ item: MediaItem, player: AVPlayer?, badge: String?, hearing: Bool,
                            onHear: (() -> Void)?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                Color.black
                if isOnline(item) {
                    PlayerSurface(player: player)
                } else {
                    VStack(spacing: 6) {
                        Image(systemName: "externaldrive.badge.xmark").font(.system(size: 26))
                        Text("\(store.source(item.sourceID)?.label ?? "Its card") isn't connected")
                            .font(.system(size: 12))
                    }
                    .foregroundStyle(Theme.textTertiary)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(badge == "B" ? Theme.accent.opacity(0.7) : Theme.stroke, lineWidth: badge == "B" ? 1.5 : 1))
            HStack(spacing: 8) {
                if let badge {
                    Text(badge).font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(Theme.background)
                        .frame(width: 16, height: 16)
                        .background(RoundedRectangle(cornerRadius: 4).fill(badge == "B" ? Theme.accent : Theme.textTertiary))
                        .accessibilityHidden(true)
                }
                Text(item.displayName).font(.system(size: 13, weight: .semibold, design: item.isInsert ? .default : .monospaced))
                    .foregroundStyle(Theme.textPrimary).lineLimit(1)
                KeeperMark(clip: item)
                Text(item.filename).font(.system(size: 11.5)).foregroundStyle(Theme.textTertiary).lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 6)
                if let size = item.shotSize {
                    Text(size).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.textSecondary)
                        .help(ShotSize.longName(size) ?? size)
                }
                Text(item.formattedDuration ?? "").font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(Theme.textTertiary)
                if let onHear {
                    Button(action: onHear) {
                        Image(systemName: hearing ? "speaker.wave.2.fill" : "speaker.slash")
                            .foregroundStyle(hearing ? Theme.textPrimary : Theme.textTertiary)
                    }
                    .buttonStyle(IconButtonStyle(size: 22))
                    .help(hearing ? "You're hearing this take" : "Hear this take instead")
                    .accessibilityLabel(hearing ? "Hearing \(item.displayName)" : "Hear \(item.displayName)")
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func transport(take: MediaItem) -> some View {
        HStack(spacing: 12) {
            Tray {
                KeyButton(playback.isPlaying ? "Pause" : "Play", shortcut: Shortcut(.space, [])) {
                    playback.togglePlay()
                }
                KeyButton("Back to \(playFrom == .head ? "Start" : playFrom == .slate ? "Slate" : "Clap")",
                          shortcut: Shortcut("r", [])) {
                    playback.rewind(thenPlay: playback.isPlaying)
                }
            }
            Tray {
                KeyButton(take.isCircled == true ? "Uncircle" : "Circle", shortcut: Shortcut("c", []),
                          help: take.isCircled == true ? "Uncircle \(takeName(take)) (C)"
                                                       : "Circle \(takeName(take)) as a keeper (C)") {
                    toggleCircle()
                }
                KeyButton(take.isNG ? "Not NG" : "NG", shortcut: Shortcut("x", []),
                          help: take.isNG ? "Mark \(takeName(take)) usable again (X)"
                                          : "Mark \(takeName(take)) no good: left out of hand-offs (X)") {
                    toggleNG()
                }
            }
            Spacer(minLength: 8)
            Text("← → takes   ↑ ↓ scenes")
                .font(.system(size: 11.5)).foregroundStyle(Theme.textTertiary)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    private func takeStrip(_ scene: SceneGroup, current: MediaItem, pinned: MediaItem?) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(scene.takes) { t in
                        TakeCard(clip: t, isCurrent: t.id == current.id, isPinned: t.id == pinned?.id) {
                            sceneID = scene.scene
                            takeID = t.id
                        } onPlay: {
                            if t.id == current.id { playback.rewind(thenPlay: true); return }
                            sceneID = scene.scene
                            takeID = t.id
                            playback.playWhenLoaded()
                        }
                        .id(t.id)
                        .contextMenu {
                            Menu("Rating") {
                                ForEach(Keeper.allCases) { k in
                                    Button { store.setKeeper(k, for: [t.id]) } label: {
                                        if t.keeper == k { Label(k.rawValue, systemImage: "checkmark") } else { Text(k.rawValue) }
                                    }
                                }
                            }
                            Button("Edit Slate…") { editing = SlateEditRequest(item: t, kind: t.isInsert ? .insert : .sceneTake) }
                            Divider()
                            MediaContextMenu(item: t)
                        }
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
            }
            .background(Theme.surface)
            .overlay(alignment: .top) { Rectangle().fill(Theme.stroke).frame(height: 1) }
            .onChange(of: current.id) { id in
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) { proxy.scrollTo(id, anchor: .center) }
            }
        }
    }

    private func takeName(_ item: MediaItem) -> String {
        if item.isInsert { return item.insert?.name.isEmpty == false ? item.insert!.name : "this insert" }
        return item.effectiveSceneTake?.take.map { "T\($0)" } ?? "this take"
    }

    // MARK: Keys with no button of their own

    private func keys(_ m: Model, scene: SceneGroup, take: MediaItem, comparing: Bool) -> some View {
        ZStack {
            Button("") { stepTake(-1) }.keyboardShortcut(.leftArrow, modifiers: [])
            Button("") { stepTake(1) }.keyboardShortcut(.rightArrow, modifiers: [])
            Button("") { stepScene(-1) }.keyboardShortcut(.upArrow, modifiers: [])
            Button("") { stepScene(1) }.keyboardShortcut(.downArrow, modifiers: [])
            if comparing {
                Button("") { compareID = nil }.keyboardShortcut(.escape, modifiers: [])
            }
        }
        .buttonStyle(.plain)
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }

    // MARK: Menu bar ▸ Log, for the take on screen

    private func logCommands(_ take: MediaItem?) -> LogCommands {
        LogCommands(
            hasSelection: take != nil,
            hasUnsure: false,
            nextUnsure: {},
            previousUnsure: {},
            setKeeper: { k in if let id = live()?.take.id { store.setKeeper(k, for: [id]) } },
            toggleCircle: { toggleCircle() },
            toggleNG: { toggleNG() },
            canEdit: take != nil,
            edit: { if let t = live()?.take { editing = SlateEditRequest(item: t, kind: t.isInsert ? .insert : .sceneTake) } },
            setLocation: nil,
            shotSizes: store.shotSizes(for: projectID),
            setShotSize: { size in if let id = live()?.take.id { store.setShotSize(size, for: [id]) } })
    }

    // MARK: Empty

    private func emptyState(_ m: Model) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "star.square.on.square").font(.system(size: 40)).foregroundStyle(Theme.textTertiary)
            Text(m.hasVideo ? "No named takes yet" : "No video clips in this film yet")
                .foregroundStyle(Theme.textSecondary)
            Text(m.hasVideo
                 ? "Selects lines up each scene's takes once their slates are read. Read and check them in Log first."
                 : "Add clips in Footage (⌘1), read their slates in Log (⌘2), then choose your takes here.")
                .font(.caption).foregroundStyle(Theme.textTertiary)
                .multilineTextAlignment(.center).frame(maxWidth: 420)
            if m.hasVideo {
                KeyButton("Go to Log", shortcut: Shortcut("2"), role: .standalone, registersShortcut: false) { openLog() }
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Where takes start playing

enum PlayFrom: String, CaseIterable, Identifiable {
    case slate, clap, head
    var id: String { rawValue }
    var title: String {
        switch self { case .slate: return "Slate"; case .clap: return "Clap"; case .head: return "Start" }
    }
    var menuTitle: String {
        switch self {
        case .slate: return "The Slate (just before the clap)"
        case .clap: return "The Clap"
        case .head: return "The Start of the Clip"
        }
    }
}

// MARK: - Scene rail row

private struct SceneRailRow: View {
    let scene: SelectsView.SceneGroup
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Circle().fill(Color(hex: SceneColor.hex(for: scene.scene)) ?? Theme.offline)
                    .frame(width: 7, height: 7)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Scene \(scene.scene)").font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(selected ? Theme.textPrimary : Theme.textSecondary)
                    Text(counts).font(.system(size: 11.5)).foregroundStyle(Theme.textTertiary)
                }
                Spacer(minLength: 4)
                if scene.isPicked {
                    HStack(spacing: 3) {
                        Image(systemName: "star.fill").font(.system(size: 9))
                        Text(pickedLabel).font(.system(size: 11, weight: .bold, design: .monospaced))
                    }
                    .foregroundStyle(Theme.accent)
                    .lineLimit(1)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(selected ? Theme.surfaceRaised : (hovering ? Theme.surface : .clear)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusRing(cornerRadius: 6)
        .onHover { hovering = $0 }
        .accessibilityLabel("Scene \(scene.scene), \(counts)" + (scene.isPicked ? ", circled \(pickedLabel)" : ", no pick yet"))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var counts: String {
        [(scene.takeCount, "take"), (scene.insertCount, "insert")]
            .filter { $0.0 > 0 }.map { "\($0.0) \($0.1)\($0.0 == 1 ? "" : "s")" }
            .joined(separator: " · ")
    }

    /// "T3", or "T2, T4" when more than one is circled.
    private var pickedLabel: String {
        scene.circled.map { $0.effectiveSceneTake?.take.map { "T\($0)" } ?? "Ins" }.joined(separator: ", ")
    }
}

// MARK: - Take card

private struct TakeCard: View {
    @ObservedObject private var accessEpoch = AccessEpoch.shared
    // MediaItem compares by id alone, so a re-rated take would look unchanged
    // to SwiftUI: observe the store and read the take fresh from it.
    @EnvironmentObject private var store: LibraryStore
    let clip: MediaItem
    private var item: MediaItem { store.item(clip.id) ?? clip }
    let isCurrent: Bool
    let isPinned: Bool
    let onSelect: () -> Void
    let onPlay: () -> Void
    @State private var thumb: NSImage?
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topLeading) {
                Group {
                    if let thumb { Image(nsImage: thumb).resizable().scaledToFill() } else { ShimmerView() }
                }
                .frame(width: 144, height: 81)
                .clipped()
                if isPinned {
                    Text("A").font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(Theme.background)
                        .frame(width: 16, height: 16)
                        .background(RoundedRectangle(cornerRadius: 4).fill(Theme.textTertiary))
                        .padding(5)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(isCurrent ? Theme.accent : (hovering ? Theme.textTertiary : Theme.stroke),
                              lineWidth: isCurrent ? 2 : 1))
            HStack(spacing: 6) {
                Text(label).font(.system(size: 12, weight: .bold, design: item.isInsert ? .default : .monospaced))
                    .foregroundStyle(isCurrent ? Theme.textPrimary : Theme.textSecondary)
                    .lineLimit(1)
                KeeperMark(clip: item)
                Spacer(minLength: 2)
                Text(item.formattedDuration ?? "").font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(Theme.textTertiary)
            }
            .frame(width: 144)
        }
        .opacity(item.isNG ? 0.5 : 1)
        .contentShape(Rectangle())
        .onTapGesture(count: 2, perform: onPlay)
        .simultaneousGesture(TapGesture().onEnded(onSelect))
        .onHover { hovering = $0 }
        .task(id: "\(item.id)|\(accessEpoch.value)") { thumb = await ThumbnailService.shared.thumbnail(for: item) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { onSelect() }
        .help("\(item.filename) — click to watch, double-click to play")
    }

    private var label: String {
        if item.isInsert { return item.insert?.name.isEmpty == false ? item.insert!.name : "Insert" }
        return item.effectiveSceneTake?.take.map { "T\($0)" } ?? "T?"
    }

    private var accessibilityText: String {
        var parts = [item.isInsert ? "Insert \(label)" : "Take \(label.dropFirst())"]
        if item.isCircled == true { parts.append("circled") }
        if item.isNG { parts.append("NG") }
        if let d = item.formattedDuration { parts.append(d) }
        return parts.joined(separator: ", ")
    }
}

/// ★ for a circled take, NG for a no-good one, nothing otherwise.
private struct KeeperMark: View {
    @EnvironmentObject private var store: LibraryStore   // see TakeCard
    let clip: MediaItem
    private var item: MediaItem { store.item(clip.id) ?? clip }
    var body: some View {
        if item.isCircled == true {
            Image(systemName: "star.fill").font(.system(size: 10)).foregroundStyle(Theme.accent)
                .accessibilityLabel("Circled")
        } else if item.isNG {
            Text("NG").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.danger)
        }
    }
}

// MARK: - Player

/// An AVPlayerView that never takes the keyboard, so Space, the arrows and
/// the letter keys stay with Selects (its inline controls still work by mouse).
private final class KeylessPlayerView: AVPlayerView {
    override var acceptsFirstResponder: Bool { false }
}

private struct PlayerSurface: NSViewRepresentable {
    let player: AVPlayer?

    func makeNSView(context: Context) -> AVPlayerView {
        let view = KeylessPlayerView()
        view.controlsStyle = .inline
        view.videoGravity = .resizeAspect
        view.showsFullScreenToggleButton = true
        view.player = player
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player { view.player = player }
    }

    static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) {
        view.player = nil
    }
}

/// The one or two players on the Selects stage. "B" is the take you're on;
/// "A" is the take pinned beside it while comparing. Both start from their
/// own start point (the clap, by default) and play together. Used on the
/// main thread only (by the view and AVFoundation's main-queue callbacks).
final class SelectsPlayback: ObservableObject {
    @Published private(set) var isPlaying = false
    /// While comparing, whose sound you hear (only one, so they don't clash).
    @Published var hearA = false { didSet { applyMute() } }
    @Published private(set) var a: AVPlayer?
    @Published private(set) var b: AVPlayer?

    private var aKey: String?
    private var bKey: String?
    private var aStart = 0.0
    private var bStart = 0.0
    /// Set while we seek both players, so the switch to a new take keeps playing.
    private var pendingPlay = false
    private var playNextLoad = false
    private var watch: AnyCancellable?

    func show(b item: MediaItem?, start: Double, a pinned: MediaItem?, start pinnedStart: Double) {
        let wasPlaying = pendingPlay || (b?.rate ?? 0) != 0 || playNextLoad
        playNextLoad = false
        var changed = false
        let bk = item.map { "\($0.id)|\(start)" }
        if bk != bKey {
            b?.pause()
            b = item.map(Self.player(for:))
            bKey = bk
            bStart = start
            watchB()
            changed = true
        }
        let ak = pinned.map { "\($0.id)|\(pinnedStart)" }
        if ak != aKey {
            a?.pause()
            a = pinned.map(Self.player(for:))
            aKey = ak
            aStart = pinnedStart
            if a == nil { hearA = false }
            changed = true
        }
        applyMute()
        if changed { rewind(thenPlay: wasPlaying) }
    }

    /// Double-clicking another take: play it as soon as it's loaded.
    func playWhenLoaded() { playNextLoad = true }

    func togglePlay() {
        if pendingPlay || (b?.rate ?? 0) != 0 { pause() } else { play() }
    }

    func play() {
        // At the end of the clip, start again from the clap.
        if let b, let item = b.currentItem, item.duration.isNumeric,
           b.currentTime().seconds >= item.duration.seconds - 0.05 {
            rewind(thenPlay: true)
            return
        }
        a?.play()
        b?.play()
        isPlaying = true
    }

    func pause() {
        pendingPlay = false
        a?.pause()
        b?.pause()
        isPlaying = false
    }

    /// Both players back to their start point, together.
    func rewind(thenPlay play: Bool) {
        pendingPlay = play
        isPlaying = play
        let group = DispatchGroup()
        for (player, t) in [(a, aStart), (b, bStart)] {
            guard let player else { continue }
            player.pause()
            group.enter()
            player.seek(to: CMTime(seconds: t, preferredTimescale: 600),
                        toleranceBefore: .zero, toleranceAfter: .zero) { _ in group.leave() }
        }
        group.notify(queue: .main) { [weak self] in
            guard let self, self.pendingPlay else { return }
            self.pendingPlay = false
            self.a?.play()
            self.b?.play()
        }
    }

    func stop() {
        pause()
        a = nil; b = nil
        aKey = nil; bKey = nil
        watch = nil
    }

    private func applyMute() {
        a?.isMuted = !hearA
        b?.isMuted = hearA && a != nil
    }

    /// Keep the Play/Pause label right when the inline controls are used or
    /// the take ends.
    private func watchB() {
        watch = b?.publisher(for: \.timeControlStatus)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in
                guard let self, !self.pendingPlay else { return }
                self.isPlaying = status != .paused
            }
    }

    private static func player(for item: MediaItem) -> AVPlayer {
        // Open the clip's source first: AVPlayer reads lazily while it plays.
        let player = AVPlayer(url: SourceAccess.shared.withAccess(to: item) { item.url })
        player.actionAtItemEnd = .pause
        return player
    }
}
