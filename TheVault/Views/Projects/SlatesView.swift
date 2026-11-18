//
//  SlatesView.swift
//  The Vault
//
//  "Scenes & Takes" mode for Film projects. Clips are grouped by scene with
//  one row per take (read off the slate and/or the spoken callout), then room
//  tone grouped by location, then clips that need review and clips with no
//  slate. Names here are in-app only — originals are never renamed; "Export
//  Renamed Copies…" writes copies.
//

import SwiftUI
import AppKit

struct SlatesView: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var settings: AppSettings
    let projectID: UUID

    @State private var editing: SlateEditRequest?
    @State private var newLocationFor: LocationAssign?
    @State private var showLocations = false
    /// Set by ⌘] / ⌘[ so the list follows the keyboard.
    @State private var scrollTarget: UUID?

    // MARK: Grouping

    /// Every bucket the view shows, computed once per render. (Each used to be
    /// a computed property that re-filtered and re-sorted the whole project on
    /// every access — several times per redraw.)
    private struct Buckets {
        var all: [MediaItem] = []
        var videos: [MediaItem] = []
        var ids: Set<UUID> = []
        var sceneGroups: [(scene: String, items: [MediaItem])] = []
        var roomToneGroups: [(location: String?, items: [MediaItem])] = []
        var needsReview: [MediaItem] = []
        var noSlate: [MediaItem] = []
        var notRead: [MediaItem] = []
        var takes = 0
        var inserts = 0
        var roomTone = 0
    }

    private func makeBuckets() -> Buckets {
        var b = Buckets()
        b.all = store.items(inProject: projectID)
        b.videos = b.all.filter { $0.kind == .video }
        b.ids = Set(b.all.map(\.id))
        var slated: [MediaItem] = [], tones: [MediaItem] = [], noSlate: [MediaItem] = []
        for v in b.videos {
            switch v.effectiveSlateStatus {
            case .detected? where v.effectiveSceneTake != nil: slated.append(v)
            case .insert?: slated.append(v)
            case .roomTone?: tones.append(v)
            case .needsReview?: b.needsReview.append(v)
            case .noSlate?: noSlate.append(v)
            case nil: b.notRead.append(v)
            default: break
            }
        }
        // Takes and inserts, scene → take → insert.
        for item in store.sortedBySceneTake(slated) {
            guard let scene = item.effectiveScene else { continue }
            if b.sceneGroups.last?.scene == scene { b.sceneGroups[b.sceneGroups.count - 1].items.append(item) }
            else { b.sceneGroups.append((scene, [item])) }
        }
        b.inserts = slated.filter(\.isInsert).count
        b.takes = slated.count - b.inserts
        // Room tone by location; detected-but-unplaced last.
        for item in store.sortedBySceneTake(tones) {
            let loc = item.roomTone?.location
            if let i = b.roomToneGroups.firstIndex(where: { $0.location == loc }) { b.roomToneGroups[i].items.append(item) }
            else { b.roomToneGroups.append((loc, [item])) }
        }
        b.roomToneGroups.sort { x, y in
            switch (x.location, y.location) {
            case let (p?, q?): return p.localizedStandardCompare(q) == .orderedAscending
            case (_?, nil): return true
            default: return false
            }
        }
        b.roomTone = tones.count
        b.noSlate = store.sortedBySceneTake(noSlate)
        return b
    }

    var body: some View {
        let b = makeBuckets()
        VStack(spacing: 0) {
            toolbar(b)
            statusLine(b)
            messages
            if b.videos.isEmpty {
                placeholder(icon: "film", title: "No video clips in this project yet",
                            detail: "Add clips from Source Media, then read their slates here.")
            } else if b.videos.allSatisfy({ $0.effectiveSlateStatus == nil }) {
                placeholder(icon: "film.stack", title: "Slates haven't been read yet",
                            detail: "Detect Scenes & Takes reads the clapperboard and the spoken callout "
                                + "(\"Scene 1B, take 1\") around the clap — on this Mac, for free. "
                                + "If there's nothing at the start, it checks for a tail slate. "
                                + "Room tone is picked up when it's called or written on the slate.")
            } else {
                list(b)
            }
        }
        .background(Theme.background)
        .sheet(item: $editing) { request in
            SlateEditSheet(item: request.item, projectID: projectID, initialKind: request.kind) { override in
                store.setSlateOverride(override, for: [request.item.id])
            }
            .environmentObject(store)
        }
        .sheet(item: $newLocationFor) { assign in
            NewLocationSheet(count: assign.targets.count,
                             existing: assign.pick ? store.locations(for: projectID) : [],
                             current: assign.pick ? assign.targets.first.flatMap { store.item($0)?.filmLocation } : nil) { name in
                store.setFilmLocation(name, for: assign.targets, in: projectID)
            }
        }
        .focusedSceneValue(\.logCommands, logCommands(b))
    }

    // MARK: Keyboard (Log menu)

    private func logCommands(_ b: Buckets) -> LogCommands {
        let sel = store.selection.intersection(b.ids)
        let unsure = b.needsReview.map(\.id)
        func step(_ forward: Bool) {
            guard !unsure.isEmpty else { return }
            let current = sel.count == 1 ? sel.first.flatMap { unsure.firstIndex(of: $0) } : nil
            let next: Int
            if let current { next = forward ? (current + 1) % unsure.count : (current - 1 + unsure.count) % unsure.count }
            else { next = forward ? 0 : unsure.count - 1 }
            store.selection = [unsure[next]]
            store.detailItemID = unsure[next]
            scrollTarget = unsure[next]
        }
        let clips = sel.compactMap { store.item($0) }
        return LogCommands(
            hasSelection: !sel.isEmpty,
            hasUnsure: !unsure.isEmpty,
            nextUnsure: { step(true) },
            previousUnsure: { step(false) },
            setKeeper: { store.setKeeper($0, for: sel) },
            toggleCircle: { store.setKeeper(clips.allSatisfy { $0.isCircled == true } ? .usable : .circled, for: sel) },
            toggleNG: { store.setKeeper(clips.allSatisfy(\.isNG) ? .usable : .ng, for: sel) },
            canEdit: sel.count == 1,
            edit: {
                if sel.count == 1, let item = clips.first {
                    editing = SlateEditRequest(item: item, kind: editKind(item))
                }
            },
            setLocation: { if !sel.isEmpty { newLocationFor = LocationAssign(targets: sel, pick: true) } },
            shotSizes: store.shotSizes(for: projectID),
            setShotSize: { store.setShotSize($0, for: sel) })
    }

    // MARK: Toolbar — adapts to the column instead of overflowing

    private enum Density { case full, icons, compact }

    /// Full labels when there's room, icon-only secondary actions when it's
    /// tighter, and the primary actions plus a More menu at the narrowest
    /// (e.g. a 1040-pt window with the detail panel open).
    private func toolbar(_ b: Buckets) -> some View {
        let pending = store.slateDetectableItems(b.ids, force: false).count
        let aiCount = store.slateAICandidates(b.ids).count
        return ViewThatFits(in: .horizontal) {
            bar(b, pending: pending, aiCount: aiCount, density: .full)
            bar(b, pending: pending, aiCount: aiCount, density: .icons)
            bar(b, pending: pending, aiCount: aiCount, density: .compact)
        }
        .controlSize(.small)
        .padding(.horizontal, 14).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surfaceRaised)
        .popover(isPresented: $showLocations, arrowEdge: .bottom) {
            LocationsPopover(projectID: projectID).environmentObject(store)
        }
    }

    private func bar(_ b: Buckets, pending: Int, aiCount: Int, density: Density) -> some View {
        HStack(spacing: 8) {
            // Clips read by an older version of the reader get an "update"
            // label, so a count appearing after an app update makes sense.
            let outdated = store.slateDetectableItems(b.ids, force: false).filter { $0.slate != nil }.count
            if pending > 0 {
                Button { store.detectSlates(b.ids) } label: {
                    Label(outdated == pending
                          ? (density == .compact ? "Update (\(pending))" : "Update Slate Readings (\(pending))")
                          : (density == .compact ? "Read (\(pending))" : "Read Slates (\(pending))"),
                          systemImage: "film.stack")
                }
                .buttonStyle(.bordered)
                .disabled(store.isDetectingSlates)
                .help(outdated == pending
                      ? "The slate reader has improved — re-read \(pending) clip(s) on this Mac. Your manual fixes are kept."
                      : "Read \(pending) slate(s) on this Mac (free): picture text + spoken callout, with tail-slate fallback")
            }

            if aiCount > 0 {
                Button {
                    store.readSlatesWithAI(b.ids, apiKey: settings.claudeKey() ?? "")
                } label: {
                    Label(density == .full ? "Ask Claude about \(aiCount) unsure clip\(aiCount == 1 ? "" : "s")"
                                           : "Ask Claude (\(aiCount))",
                          systemImage: "sparkles")
                }
                .buttonStyle(.bordered)
                .disabled(!settings.hasClaudeKey || store.isDetectingSlates)
            .help(settings.hasClaudeKey
                  ? "Send \(aiCount) clip(s) the on-device pass couldn't settle to Claude — uses API credits. "
                    + "No-slate clips also get a short shot description for their name."
                  : "Add a Claude API key in Settings ▸ Claude API")
            }

            Spacer(minLength: 12)

            if density != .compact {
                Group {
                    Button { showLocations = true } label: {
                        Label("Locations (\(store.locations(for: projectID).count))", systemImage: "mappin.and.ellipse")
                    }
                    .help("Where this film shoots — assign shots and room tone to these")
                }
                .buttonStyle(.bordered)
                .labelStyle(DensityLabelStyle(iconOnly: density == .icons))
            }

            Menu {
                if density == .compact {
                    Button("Locations…") { showLocations = true }
                    Divider()
                }
                Button("Sort Clips by Scene/Take") { store.sortProjectBySceneTake(projectID) }
                    .disabled(b.all.isEmpty)
                    .help("Drag-outs and copies follow this order")
                Button("Re-read All Slates") { store.detectSlates(b.ids, force: true) }
                    .disabled(store.isDetectingSlates || b.videos.isEmpty)
            } label: {
                Label("More", systemImage: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .accessibilityLabel("More actions")
            .help("More actions")
        }
    }

    /// Counts get their own line so they never crowd out the actions.
    private func statusLine(_ b: Buckets) -> some View {
        let ng = b.videos.filter(\.isNG).count
        let circled = b.videos.filter { $0.isCircled == true }.count
        let parts: [(Int, String)] = [(b.takes, "take"), (circled, "circled"), (b.inserts, "insert"),
                                      (b.roomTone, "room tone"), (b.needsReview.count, "to check"),
                                      (b.noSlate.count, "no slate"), (ng, "NG"), (b.notRead.count, "not read")]
        return Text(parts.filter { $0.0 > 0 }
                        .map { n, word in "\(n) \(word)" + (n != 1 && (word == "take" || word == "insert") ? "s" : "") }
                        .joined(separator: " · "))
            .font(.caption.monospacedDigit())
            .foregroundStyle(Theme.textTertiary)
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14).padding(.vertical, 4)
            .background(Theme.surfaceRaised)
            .overlay(alignment: .bottom) { Divider().overlay(Theme.stroke) }
    }

    @ViewBuilder
    private var messages: some View {
        let lines: [(String, String, Color)] = [
            store.slateError.map { ($0, "exclamationmark.triangle", Theme.danger) },
            store.slateNotice.map { ($0, "info.circle", Theme.textSecondary) }
        ].compactMap { $0 }
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(lines, id: \.0) { text, icon, color in
                    Label(text, systemImage: icon).font(.caption).foregroundStyle(color)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14).padding(.vertical, 6)
            .background(Theme.surface)
        }
    }

    // MARK: List — native selection: arrow keys, ⇧/⌘-click, ⌘A, focus ring

    private func list(_ b: Buckets) -> some View {
        ScrollViewReader { proxy in
        List(selection: $store.selection) {
            // What the reader wasn't sure of comes first: that's the work.
            if !b.needsReview.isEmpty {
                Section {
                    ForEach(b.needsReview) { row($0) }
                } header: {
                    sectionHeader("Needs Your Eye", count: b.needsReview.count, icon: "eye",
                                  detail: "pick a reading, or ⌘] to step through")
                }
            }
            ForEach(b.sceneGroups, id: \.scene) { group in
                Section {
                    ForEach(group.items) { row($0) }
                } header: {
                    let ins = group.items.filter(\.isInsert).count
                    let locs = Set(group.items.compactMap(\.filmLocation))
                    let place = locs.count == 1 ? locs.first : (locs.count > 1 ? "\(locs.count) locations" : nil)
                    sectionHeader("Scene \(group.scene)", count: group.items.count, icon: "film",
                                  detail: ins > 0 ? [(group.items.count - ins, "take"), (ins, "insert")]
                                      .filter { $0.0 > 0 }.map { "\($0.0) \($0.1)\($0.0 == 1 ? "" : "s")" }
                                      .joined(separator: " · ") : nil,
                                  place: place,
                                  menu: AnyView(locationMenu(for: Set(group.items.map(\.id)),
                                                             title: "Set Location for Scene \(group.scene)",
                                                             current: locs.count == 1 ? locs.first : nil)))
                }
            }
            ForEach(b.roomToneGroups, id: \.location) { group in
                Section {
                    ForEach(group.items) { row($0) }
                } header: {
                    sectionHeader(group.location.map { "Room Tone · \($0)" } ?? "Room Tone · Location not set",
                                  count: group.items.count, icon: "waveform")
                }
            }
            if !b.noSlate.isEmpty {
                Section {
                    ForEach(b.noSlate) { row($0) }
                } header: {
                    sectionHeader("No Slate", count: b.noSlate.count, icon: "rectangle.slash")
                }
            }
            if !b.notRead.isEmpty {
                Section {
                    ForEach(b.notRead) { row($0) }
                } header: {
                    sectionHeader("Not Read Yet", count: b.notRead.count, icon: "clock")
                }
            }
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .onChange(of: store.selection) { sel in
            // One clip selected (by click or arrow key) → show it in the detail panel.
            if sel.count == 1, let id = sel.first, b.ids.contains(id) { store.detailItemID = id }
        }
        .onChange(of: scrollTarget) { id in
            guard let id else { return }
            withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id, anchor: .center) }
            scrollTarget = nil
        }
        }
    }

    private func row(_ item: MediaItem) -> some View {
        SlateRow(item: item, onEdit: { kind in editing = SlateEditRequest(item: item, kind: kind) })
            .onDrag {
                if !store.selection.contains(item.id) { store.selection = [item.id] }
                return MediaDrag.itemProvider(for: item)
            }
            .contextMenu {
                let targets = store.selection.contains(item.id) ? store.selection : [item.id]
                Button("Edit Slate…") { editing = SlateEditRequest(item: item, kind: editKind(item)) }
                Menu(targets.count > 1 ? "Rating (\(targets.count) clips)" : "Rating") {
                    ForEach(Keeper.allCases) { k in
                        Button { store.setKeeper(k, for: targets) } label: {
                            if item.keeper == k { Label(k.rawValue, systemImage: "checkmark") } else { Text(k.rawValue) }
                        }
                    }
                }
                shotSizeMenu(for: item)
                locationMenu(for: targets, title: nil, current: item.effectiveLocation)
                Divider()
                if item.slateOverride != nil {
                    Button("Go Back to Detected Reading") { store.setSlateOverride(nil, for: [item.id]) }
                }
                Button("Re-read Slate") { store.detectSlates([item.id], force: true) }
                    .disabled(store.isDetectingSlates)
                Divider()
                MediaContextMenu(item: item)
            }
    }

    private func editKind(_ item: MediaItem) -> SlateEditSheet.Kind {
        item.isRoomTone ? .roomTone : item.isInsert ? .insert : item.isNoSlate ? .noSlate : .sceneTake
    }

    /// Right-click ▸ Shot Size. Applies to every selected clip when the clicked
    /// one is part of the selection (⌘/⇧-click to select several).
    @ViewBuilder
    private func shotSizeMenu(for item: MediaItem) -> some View {
        let targets = store.selection.contains(item.id) ? store.selection : [item.id]
        Menu(targets.count > 1 ? "Shot Size (\(targets.count) clips)" : "Shot Size") {
            ForEach(store.shotSizes(for: projectID), id: \.self) { size in
                Button {
                    store.setShotSize(size, for: targets)
                } label: {
                    if item.shotSize == size { Label(menuTitle(size), systemImage: "checkmark") }
                    else { Text(menuTitle(size)) }
                }
            }
            Divider()
            Button("Custom…") { editing = SlateEditRequest(item: item, kind: item.isInsert ? .insert : .sceneTake) }
            Button("None") { store.setShotSize(nil, for: targets) }
        }
    }

    private func menuTitle(_ size: String) -> String {
        ShotSize.longName(size).map { "\(size) — \($0)" } ?? size
    }

    /// Location ▸ for one or more clips (the selection when the clicked clip is in it).
    private func locationMenu(for targets: Set<UUID>, title: String?, current: String?) -> some View {
        Menu(title ?? (targets.count > 1 ? "Location (\(targets.count) clips)" : "Location")) {
            ForEach(store.locations(for: projectID), id: \.self) { loc in
                Button {
                    store.setFilmLocation(loc, for: targets, in: projectID)
                } label: {
                    if current == loc { Label(loc, systemImage: "checkmark") } else { Text(loc) }
                }
            }
            Divider()
            Button("New Location…") { newLocationFor = LocationAssign(targets: targets) }
            Button("None") { store.setFilmLocation(nil, for: targets, in: projectID) }
        }
    }

    private func sectionHeader(_ title: String, count: Int, icon: String, detail: String? = nil,
                               place: String? = nil, menu: AnyView? = nil) -> some View {
        HStack(spacing: 8) {
            Label(title, systemImage: icon).font(.headline).foregroundStyle(Theme.textPrimary)
            if let detail { Text(detail).font(.caption).foregroundStyle(Theme.textTertiary) }
            if let place {
                Label(place, systemImage: "mappin").font(.caption).foregroundStyle(Theme.textSecondary)
            }
            Spacer()
            Text("\(count)").font(.caption).foregroundStyle(Theme.textTertiary)
            if let menu {
                Menu { menu } label: { Image(systemName: "mappin.and.ellipse") }
                    .accessibilityLabel("Set location for \(title)")
                    .menuStyle(.borderlessButton).fixedSize()
                    .help("Set the location for every clip in this scene")
            }
        }
        .padding(.vertical, 4)
    }

    private func placeholder(icon: String, title: String, detail: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 40)).foregroundStyle(Theme.textTertiary)
            Text(title).foregroundStyle(Theme.textSecondary)
            Text(detail).font(.caption).foregroundStyle(Theme.textTertiary)
                .multilineTextAlignment(.center).frame(maxWidth: 420)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Which clip to edit, and which kind the sheet should open on.
struct SlateEditRequest: Identifiable {
    let item: MediaItem
    let kind: SlateEditSheet.Kind
    var id: UUID { item.id }
}

// MARK: - Row

private struct SlateRow: View {
    @EnvironmentObject private var store: LibraryStore
    let item: MediaItem
    let onEdit: (SlateEditSheet.Kind) -> Void
    @State private var thumb: NSImage?

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let thumb { Image(nsImage: thumb).resizable().scaledToFill() } else { ShimmerView() }
            }
            .frame(width: 72, height: 48)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(title).font(.body.weight(.semibold)).foregroundStyle(Theme.textPrimary).lineLimit(1)
                    if item.isNG {
                        Text("NG")
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(Capsule().strokeBorder(Theme.danger))
                            .foregroundStyle(Theme.danger)
                            .help("No good — left out of hand-offs")
                    }
                    if let size = item.shotSize {
                        // Neutral: amber is reserved for circled takes and the next step.
                        Text(size)
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(Capsule().fill(Theme.surfaceRaised))
                            .overlay(Capsule().strokeBorder(Theme.stroke))
                            .foregroundStyle(Theme.textPrimary)
                            .help(ShotSize.longName(size) ?? size)
                    }
                    if item.slateOverride != nil, !item.isInsert { chip("Manual", icon: "hand.point.up.left") }
                    if item.isRoomTone, item.slateOverride == nil { chip("Heard “room tone”", icon: "waveform") }
                    if !item.isRoomTone, let loc = item.filmLocation { chip(loc, icon: "mappin") }
                    ForEach(evidence, id: \.self) { chip($0.displayName, icon: $0.symbolName) }
                }
                // VoiceOver reads the name, size, location and evidence as one line.
                .accessibilityElement(children: .combine)
                if let note = item.roomTone?.note, !note.isEmpty {
                    Text(note).font(.caption).foregroundStyle(Theme.textSecondary).lineLimit(2)
                }
                Text(item.filename).font(.caption).foregroundStyle(Theme.textTertiary).lineLimit(1)
                if item.slateOverride == nil, item.slate?.status == .needsReview { reviewLine }
                if item.slateOverride == nil, item.slate?.status == .detected, let note = item.slate?.reviewNote {
                    Text(note).font(.caption2).foregroundStyle(Theme.textTertiary)
                }
                if item.isRoomTone, item.roomTone == nil {
                    Button("Add location…") { onEdit(.roomTone) }
                        .buttonStyle(.bordered).controlSize(.mini)
                }
                if item.isNoSlate {
                    Button("Make Insert…") { onEdit(.insert) }
                        .buttonStyle(.bordered).controlSize(.mini)
                        .help("File this under a scene as an insert, with your own name")
                }
            }
            Spacer()
            if let d = item.formattedDuration {
                Text(d).font(.caption).foregroundStyle(Theme.textTertiary)
            }
            if !item.isRoomTone {
                Button { store.setKeeper(item.isCircled == true ? .usable : .circled, for: [item.id]) } label: {
                    Image(systemName: item.isCircled == true ? "star.fill" : "star")
                        .foregroundStyle(item.isCircled == true ? Theme.accent : Theme.textTertiary)
                }
                .buttonStyle(.plain)
                .help(item.isCircled == true ? "Circled take — click to uncircle (⌘K)" : "Circle this take (⌘K)")
                .accessibilityLabel(item.isCircled == true ? "Uncircle \(title)" : "Circle \(title)")
            }
            Button { onEdit(item.isRoomTone ? .roomTone : item.isInsert ? .insert : .sceneTake) } label: {
                Image(systemName: "pencil")
            }
                .buttonStyle(.plain).foregroundStyle(Theme.textSecondary)
                .help("Set scene/take, insert, room tone, no slate, and shot size")
                .accessibilityLabel("Edit \(title)")
        }
        .padding(.vertical, 4)
        .opacity(item.isNG ? 0.55 : 1)
        .contentShape(Rectangle())
        .task(id: item.id) { thumb = await ThumbnailService.shared.thumbnail(for: item) }
    }

    private var title: String {
        switch item.effectiveSlateStatus {
        case .needsReview?:
            if let st = item.effectiveSceneTake { return "\(st.label)?" }
        case .noSlate?:
            return item.shotDescription ?? "No Slate"
        case .roomTone?:
            if let d = item.roomTone?.location { return "Room Tone — \(d)" }
            return "Room Tone"
        case .insert?:
            if let ins = item.insert { return ins.name.isEmpty ? "Insert" : "Insert — \(ins.name)" }
        default: break
        }
        return item.displayName
    }

    private var evidence: [SlateEvidence] {
        guard item.slateOverride == nil, let ev = item.slate?.evidence else { return [] }
        return SlateEvidence.allCases.filter { ev.contains($0) }
    }

    /// Both readings side by side, with one-click picks.
    @ViewBuilder
    private var reviewLine: some View {
        let slate = item.slate
        HStack(spacing: 8) {
            if let note = slate?.reviewNote {
                Text(note).font(.caption).foregroundStyle(Theme.warning)
            }
            if let v = slate?.visualReading, let scene = v.scene, v.take != nil,
               v != slate?.audioReading {
                pick("Use slate \(v.label)", SceneTake(scene: scene, take: v.take))
            }
            if let a = slate?.audioReading, let scene = a.scene, a.take != nil {
                pick("Use audio \(a.label)", SceneTake(scene: scene, take: a.take))
            }
            if let best = slate?.sceneTake, best.take != nil,
               SlateReading(scene: best.scene, take: best.take) != slate?.visualReading,
               SlateReading(scene: best.scene, take: best.take) != slate?.audioReading {
                // The best guess differs from both raw readings (e.g. matched to
                // the takes around it) — offer it directly.
                pick(slate?.preRun != nil ? "Use \(best.label)" : "Confirm \(best.label)", best)
            }
            Button("Edit…") { onEdit(.sceneTake) }.buttonStyle(.link).font(.caption)
        }
    }

    private func pick(_ title: String, _ st: SceneTake) -> some View {
        Button(title) { store.setSlateOverride(.sceneTake(st), for: [item.id]) }
            .buttonStyle(.bordered).controlSize(.mini)
    }

    private func chip(_ text: String, icon: String) -> some View {
        Label(text, systemImage: icon)
            .font(.caption2)
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(Capsule().fill(Theme.surfaceRaised))
            .foregroundStyle(Theme.textSecondary)
    }
}

// MARK: - Edit sheet

struct SlateEditSheet: View {
    enum Kind: String, CaseIterable, Identifiable {
        case sceneTake = "Scene & Take"
        case insert = "Insert"
        case roomTone = "Room Tone"
        case noSlate = "No Slate"
        var id: String { rawValue }
    }

    @EnvironmentObject private var store: LibraryStore
    let item: MediaItem
    let projectID: UUID
    let initialKind: Kind
    let onSave: (SlateOverride?) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var kind: Kind = .sceneTake
    @State private var text = ""
    @State private var location = ""
    @State private var newLocation = ""
    @State private var note = ""
    @State private var insertScene = ""
    @State private var insertName = ""
    @State private var shotSize = ""          // "" = none
    @State private var customShotSize = ""
    @State private var shotLocation = ""      // "" = none
    @State private var newShotLocation = ""

    private static let customSizeTag = "\u{0}custom"

    private static let newLocationTag = "\u{0}new"

    /// "1B T1", "1B2 T1", "scene 1b take 1", "12A tk 3", or just "1B".
    static func parse(_ input: String) -> SceneTake? {
        let r = SpokenSlateParser.parse(input)
        if let scene = r.scene { return SceneTake(scene: scene, take: r.take) }
        return SceneTake.normalizedScene(input).map { SceneTake(scene: $0, take: nil) }
    }

    private var parsed: SceneTake? { Self.parse(text) }
    private var locations: [String] { store.locations(for: projectID) }
    private var chosenLocation: String {
        (location == Self.newLocationTag ? newLocation : location).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSave: Bool {
        switch kind {
        case .sceneTake: return parsed != nil
        case .insert: return Self.validScene(insertScene) != nil
        case .roomTone: return !chosenLocation.isEmpty
        case .noSlate: return true
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(item.filename).font(.caption).foregroundStyle(.secondary)

            Picker("", selection: $kind) {
                ForEach(Kind.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            switch kind {
            case .sceneTake: sceneTakeFields
            case .insert: insertFields
            case .roomTone: roomToneFields
            case .noSlate:
                Text("Marks this clip as having no slate. It keeps its filename, or a short shot "
                     + "description once Claude has seen it.")
                    .font(.callout).foregroundStyle(.secondary)
            }

            if kind != .roomTone {
                shotSizeFields
                shotLocationField
            }

            HStack {
                if item.slateOverride != nil {
                    Button("Clear Manual Setting") { save(nil) }
                        .help("Go back to what was detected")
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { commit() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
            }
        }
        .padding(20)
        .frame(width: 440)
        .onAppear(perform: load)
    }

    @ViewBuilder
    private var sceneTakeFields: some View {
        TextField("e.g. 1B T1  or  scene 1B take 1", text: $text)
            .textFieldStyle(.roundedBorder)
            .onSubmit { if canSave { commit() } }
        Group {
            if let parsed { Text("→ \(parsed.longLabel)") }
            else if text.isEmpty { Text("Type a scene and take.") }
            else { Text("Couldn't read that — try \"1B T1\".").foregroundStyle(Theme.warning) }
        }
        .font(.callout)

        if let slate = item.slate, item.slateOverride == nil {
            VStack(alignment: .leading, spacing: 2) {
                if let v = slate.visualReading { Text("Slate read: \(v.label)") }
                if let a = slate.audioReading { Text("Audio heard: \(a.label)") }
                if let t = slate.transcript, !t.isEmpty { Text("“\(t)”").italic().lineLimit(2) }
            }
            .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var projectScenes: [String] { store.scenes(in: projectID) }

    /// A scene like "2D" or "12" (takes and inserts share this format).
    static func validScene(_ s: String) -> String? {
        SceneTake.normalizedScene(s)
    }

    @ViewBuilder
    private var insertFields: some View {
        HStack {
            TextField("Scene, e.g. 2D", text: $insertScene)
                .textFieldStyle(.roundedBorder)
                .frame(width: 120)
            if !projectScenes.isEmpty {
                Menu("Scenes") {
                    ForEach(projectScenes, id: \.self) { sc in Button("Scene \(sc)") { insertScene = sc } }
                }
                .fixedSize()
            }
            Spacer()
        }
        TextField("Name it — e.g. Laptop screen, Phone buzzing", text: $insertName)
            .textFieldStyle(.roundedBorder)
            .onSubmit { if canSave { commit() } }
        Group {
            if let sc = Self.validScene(insertScene) {
                Text("→ " + InsertInfo(scene: sc, name: insertName.trimmingCharacters(in: .whitespaces)).label)
            } else if insertScene.isEmpty { Text("Which scene does this insert belong to?") }
            else { Text("Scene should look like \"2D\", \"12\" or \"1B2\".").foregroundStyle(Theme.warning) }
        }
        .font(.callout)
    }

    @ViewBuilder
    private var shotLocationField: some View {
        HStack {
            Picker("Location", selection: $shotLocation) {
                Text("None").tag("")
                ForEach(locations, id: \.self) { Text($0).tag($0) }
                Divider()
                Text("New location…").tag(Self.newLocationTag)
            }
            .fixedSize()
            if shotLocation == Self.newLocationTag {
                TextField("e.g. Kitchen — Maya's apartment", text: $newShotLocation)
                    .textFieldStyle(.roundedBorder)
            }
        }
    }

    @ViewBuilder
    private var shotSizeFields: some View {
        HStack {
            Picker("Shot size", selection: $shotSize) {
                Text("None").tag("")
                ForEach(store.shotSizes(for: projectID), id: \.self) { size in
                    Text(ShotSize.longName(size).map { "\(size) — \($0)" } ?? size).tag(size)
                }
                Divider()
                Text("Custom…").tag(Self.customSizeTag)
            }
            .fixedSize()
            if shotSize == Self.customSizeTag {
                TextField("e.g. Cowboy, Insert, Low angle", text: $customShotSize)
                    .textFieldStyle(.roundedBorder)
            }
        }
    }

    @ViewBuilder
    private var roomToneFields: some View {
        Picker("Location", selection: $location) {
            if locations.isEmpty { Text("Choose…").tag("") }
            ForEach(locations, id: \.self) { Text($0).tag($0) }
            Divider()
            Text("New location…").tag(Self.newLocationTag)
        }
        if location == Self.newLocationTag || locations.isEmpty {
            TextField("New location, e.g. Kitchen — Maya's apartment", text: $newLocation)
                .textFieldStyle(.roundedBorder)
                .onAppear { location = Self.newLocationTag }
        }
        VStack(alignment: .leading, spacing: 4) {
            Text("Where in the location, and anything that matters for matching")
                .font(.caption).foregroundStyle(.secondary)
            TextField("e.g. By the window, fridge unplugged, heater off", text: $note, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(2...4)
        }
        if let place = item.locationName, locations.isEmpty || location == Self.newLocationTag, newLocation.isEmpty {
            Button("Use “\(place)” from the clip's GPS") { newLocation = place }
                .buttonStyle(.link).font(.caption)
        }
    }

    private func load() {
        kind = initialKind
        text = item.effectiveSceneTake?.label.replacingOccurrences(of: " T?", with: "") ?? ""
        shotSize = item.shotSize ?? ""
        shotLocation = item.filmLocation ?? ""
        if let size = item.shotSize, !store.shotSizes(for: projectID).contains(size) {
            shotSize = Self.customSizeTag; customShotSize = size
        }
        if let ins = item.insert {
            insertScene = ins.scene; insertName = ins.name
        } else {
            insertScene = item.slate?.sceneTake?.scene ?? ""
            insertName = item.shotDescription ?? ""
        }
        if let info = item.roomTone {
            location = info.location
            note = info.note ?? ""
        } else {
            location = locations.last ?? Self.newLocationTag
        }
    }

    private func commit() {
        if kind != .roomTone {
            if shotSize == Self.customSizeTag {
                let custom = store.addShotSize(customShotSize, to: projectID)
                store.setShotSize(custom, for: [item.id])
            } else {
                store.setShotSize(shotSize.isEmpty ? nil : shotSize, for: [item.id])
            }
            let loc = shotLocation == Self.newLocationTag ? newShotLocation : shotLocation
            store.setFilmLocation(loc.isEmpty ? nil : loc, for: [item.id], in: projectID)
        }
        switch kind {
        case .sceneTake:
            if let parsed { save(.sceneTake(parsed)) }
        case .insert:
            if let sc = Self.validScene(insertScene) {
                save(.insert(InsertInfo(scene: sc, name: insertName.trimmingCharacters(in: .whitespacesAndNewlines))))
            }
        case .noSlate:
            save(.noSlate)
        case .roomTone:
            // A new location is added to the project's list as it's used.
            guard let loc = store.addLocation(chosenLocation, to: projectID) else { return }
            let trimmedNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
            save(.roomTone(RoomToneInfo(location: loc, note: trimmedNote.isEmpty ? nil : trimmedNote)))
        }
    }

    private func save(_ override: SlateOverride?) {
        onSave(override)
        dismiss()
    }
}

// MARK: - Locations

/// The film's shooting locations: add, rename (updates its room-tone clips),
/// and remove when no room tone uses it.
private struct LocationsPopover: View {
    @EnvironmentObject private var store: LibraryStore
    let projectID: UUID
    @State private var newName = ""
    @State private var renaming: String?
    @State private var renameText = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Locations").font(.headline)
            Text("Where this film shoots. Assign shots and room tone to these.")
                .font(.caption).foregroundStyle(.secondary)

            let locations = store.locations(for: projectID)
            if locations.isEmpty {
                Text("No locations yet.").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(locations, id: \.self) { loc in
                HStack {
                    if renaming == loc {
                        TextField("Name", text: $renameText)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { finishRename(loc) }
                        Button("Done") { finishRename(loc) }
                    } else {
                        Text(loc)
                        Spacer()
                        let used = store.clipCount(at: loc, in: projectID)
                        Text(used == 1 ? "1 clip" : "\(used) clips")
                            .font(.caption).foregroundStyle(.secondary)
                        Button { renaming = loc; renameText = loc } label: { Image(systemName: "pencil") }
                            .accessibilityLabel("Rename \(loc)")
                            .buttonStyle(.plain)
                            .help("Rename (updates every clip filed there)")
                        Button { store.removeLocation(loc, from: projectID) } label: { Image(systemName: "minus.circle") }
                            .accessibilityLabel("Remove \(loc)")
                            .buttonStyle(.plain)
                            .disabled(used > 0)
                            .help(used > 0 ? "In use by \(used) clip(s) — move them first" : "Remove")
                    }
                }
            }
            Divider()
            HStack {
                TextField("Add a location, e.g. Kitchen", text: $newName)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(add)
                Button("Add", action: add).disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(14)
        .frame(width: 340)
    }

    private func add() {
        store.addLocation(newName, to: projectID)
        newName = ""
    }

    private func finishRename(_ old: String) {
        store.renameLocation(old, to: renameText, in: projectID)
        renaming = nil
    }
}

// MARK: - Assign a new location to clips

struct LocationAssign: Identifiable {
    let id = UUID()
    let targets: Set<UUID>
    /// Offer the project's existing locations too (⌘L), not just a new one.
    var pick = false
}

// MARK: - Log commands (menu bar ▸ Log)

struct LogCommands {
    let hasSelection: Bool
    let hasUnsure: Bool
    let nextUnsure: () -> Void
    let previousUnsure: () -> Void
    let setKeeper: (Keeper) -> Void
    let toggleCircle: () -> Void
    let toggleNG: () -> Void
    let canEdit: Bool
    let edit: () -> Void
    let setLocation: () -> Void
    let shotSizes: [String]
    let setShotSize: (String?) -> Void
}

private struct LogCommandsKey: FocusedValueKey { typealias Value = LogCommands }

extension FocusedValues {
    var logCommands: LogCommands? {
        get { self[LogCommandsKey.self] }
        set { self[LogCommandsKey.self] = newValue }
    }
}

private struct NewLocationSheet: View {
    let count: Int
    /// Existing locations to pick from (⌘L); empty when creating one.
    var existing: [String] = []
    var current: String?
    let onSave: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(existing.isEmpty ? "New Location" : "Set Location").font(.headline)
            if !existing.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(existing, id: \.self) { loc in
                        Button {
                            onSave(loc); dismiss()
                        } label: {
                            Label(loc, systemImage: loc == current ? "checkmark.circle.fill" : "mappin")
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.bordered)
                    }
                }
                Text("Or add a new one:").font(.caption).foregroundStyle(.secondary)
            }
            Text(count == 1 ? "Adds it to the project and files this clip there."
                            : "Adds it to the project and files these \(count) clips there.")
                .font(.caption).foregroundStyle(.secondary)
            TextField("e.g. Kitchen — Maya's apartment", text: $name)
                .textFieldStyle(.roundedBorder)
                .onSubmit(save)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add", action: save).keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20).frame(width: 360)
    }

    private func save() {
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        onSave(name)
        dismiss()
    }
}

// MARK: - Adaptive label style

/// Icon-only when space is tight. The title is kept as the control's
/// accessibility label, and callers give it a tooltip.
struct DensityLabelStyle: LabelStyle {
    let iconOnly: Bool

    func makeBody(configuration: Configuration) -> some View {
        Group {
            if iconOnly { Label(configuration).labelStyle(.iconOnly) }
            else { Label(configuration).labelStyle(.titleAndIcon) }
        }
    }
}
