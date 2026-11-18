//
//  ProjectView.swift
//  The Vault
//
//  A project is four steps, in the order the work happens before the edit:
//
//   1 Footage  — add the card/folder, pick what belongs in the project.
//   2 Log      — films: scenes & takes (fix only what the machine is unsure
//                of, circle keepers). Other projects: flagged clips + content.
//   3 Sketch   — block out the cut.
//   4 Hand Off — a file your editor opens, or renamed copies.
//
//  ⌘1–⌘4 jump between steps; the project remembers the step you were on.
//

import SwiftUI
import AppKit

struct ProjectView: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var settings: AppSettings
    let projectID: UUID

    enum Step: String, CaseIterable, Identifiable {
        case footage, log, sketch, handOff
        var id: String { rawValue }
        var number: Int { (Self.allCases.firstIndex(of: self) ?? 0) + 1 }
        var title: String {
            switch self {
            case .footage: return "Footage"
            case .log: return "Log"
            case .sketch: return "Sketch"
            case .handOff: return "Hand Off"
            }
        }
    }

    @State private var step: Step = .footage
    @State private var projectAction: ProjectAction?
    @State private var confirmClear = false

    private var project: Project? { store.project(projectID) }
    private var isFilm: Bool { project?.type == .film }
    private var items: [MediaItem] { store.items(inProject: projectID) }
    private var noun: String { isFilm ? "film" : "project" }

    var body: some View {
        VStack(spacing: 0) {
            header
            stepBar
            Divider().overlay(Theme.stroke)
            content
        }
        .background(Theme.background)
        .projectActions($projectAction)
        .onAppear {
            step = store.lastStep(for: projectID).flatMap(Step.init(rawValue:)) ?? defaultStep
            store.setVisibleItems(items.map(\.id))
        }
        .onChange(of: step) { newStep in
            store.setLastStep(newStep.rawValue, for: projectID)
            store.clearSelection()
        }
        .confirmationDialog("Remove all \(items.count) clips from this \(noun)?",
                            isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Remove All", role: .destructive) {
                store.clearProjectMembers(projectID)
                store.clearSelection()
                step = .footage
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Your sources and footage stay exactly as they are — this only clears which clips are in the \(noun), so you can pick again. Edit ▸ Undo puts them back.")
        }
    }

    /// A new project starts at Footage; one with clips at Log.
    private var defaultStep: Step { items.isEmpty ? .footage : .log }

    @ViewBuilder
    private var content: some View {
        switch step {
        case .footage:
            FootageStepView(projectID: projectID)
        case .log:
            if items.isEmpty { needsFootage("Pick the clips that belong in this \(noun) first.") }
            else if isFilm { SlatesView(projectID: projectID) }
            else { NonFilmLogView(projectID: projectID) }
        case .sketch:
            if items.isEmpty { needsFootage("The Sketch is built from the clips in this \(noun).") }
            else { SketchView(projectID: projectID) }
        case .handOff:
            HandOffView(projectID: projectID, openLog: { step = .log })
        }
    }

    private func needsFootage(_ detail: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "tray").font(.system(size: 36)).foregroundStyle(Theme.textTertiary)
            Text("No clips in this \(noun) yet").font(.headline).foregroundStyle(Theme.textSecondary)
            Text(detail).font(.callout).foregroundStyle(Theme.textTertiary)
            Button { step = .footage } label: { Label("Go to Footage", systemImage: "arrow.left") }
                .buttonStyle(.borderedProminent).tint(Theme.accent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Header — stable: it doesn't change shape when you select clips

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                if let project {
                    Image(systemName: project.type.symbolName)
                        .font(.title3)
                        .foregroundStyle(Theme.textSecondary)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(project.name).font(.title3.weight(.semibold)).foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                        Text(subtitle(project)).font(.caption).foregroundStyle(Theme.textTertiary)
                    }
                }
                Spacer(minLength: 12)
                readFootageControl
                moreMenu
            }
            if let error = store.enhancementError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(Theme.danger)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10).padding(.bottom, 6)
        .background(Theme.surface)
    }

    private func subtitle(_ project: Project) -> String {
        let sources = store.sources(ownedBy: projectID).count
        return "\(project.type.displayName) · \(items.count) clip\(items.count == 1 ? "" : "s") · "
            + "\(sources) source\(sources == 1 ? "" : "s")"
    }

    /// The one free, on-device pass: quality check + slates (films). Shows
    /// progress while it runs and steps aside when everything's been read.
    @ViewBuilder
    private var readFootageControl: some View {
        let ids = Set(items.map(\.id))
        let unread = store.unreadItems(ids, film: isFilm).count
        if store.isReadingFootage {
            HStack(spacing: 8) {
                ProgressView(value: store.isDetectingSlates ? store.slateProgress : store.analysisProgress)
                    .frame(width: 90)
                Text(store.isDetectingSlates ? "Reading slates…" : "Checking footage…")
                    .font(.caption).foregroundStyle(Theme.textSecondary)
            }
        } else if unread > 0 {
            Button { store.readFootage(ids, film: isFilm) } label: {
                Label("Read Footage (\(unread))", systemImage: "wand.and.stars")
            }
            // The next step only while sorting; later steps keep their own primary action.
            .buttonStyle(.borderedProminent)
            .tint(step == .footage || step == .log ? Theme.accent : Theme.surfaceRaised)
            .controlSize(.small)
            .help(isFilm
                  ? "Read \(unread) clip(s) on this Mac — slates, callouts and a quality check. Free; nothing is uploaded."
                  : "Check \(unread) clip(s) on this Mac for quality problems and content. Free; nothing is uploaded.")
        } else if !items.isEmpty {
            Label("All read", systemImage: "checkmark.circle")
                .font(.caption).foregroundStyle(Theme.textTertiary)
                .help("Every clip in this \(noun) has been read on this Mac")
        }
    }

    private var moreMenu: some View {
        Menu {
            if let project { ProjectMenuItems(project: project, pending: $projectAction) }
            Divider()
            let candidates = store.enrichmentCandidates(Set(items.map(\.id))).count
            Button(store.isEnhancing ? "Tagging with Claude…" : "Tag Content with Claude (\(candidates))…") {
                store.enhanceItems(Set(items.map(\.id)), apiKey: settings.claudeKey() ?? "")
            }
            .disabled(!settings.hasClaudeKey || store.isEnhancing || candidates == 0)
            Button("Remove All Clips from \(isFilm ? "Film" : "Project")…") { confirmClear = true }
                .disabled(items.isEmpty)
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .accessibilityLabel("Project actions")
        .help("Rename, change type, delete, and more")
    }

    // MARK: Steps

    private var stepBar: some View {
        HStack(spacing: 2) {
            ForEach(Step.allCases) { s in
                stepButton(s)
                if s != Step.allCases.last {
                    Image(systemName: "chevron.compact.right")
                        .foregroundStyle(Theme.textTertiary.opacity(0.6))
                        .accessibilityHidden(true)
                }
            }
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 4)
        .background(Theme.surface)
    }

    private func stepButton(_ s: Step) -> some View {
        let selected = step == s
        let badge = stepBadge(s)
        return Button { step = s } label: {
            HStack(spacing: 6) {
                Text("\(s.number)")
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .frame(width: 16, height: 16)
                    .background(Circle().fill(selected ? Theme.accent : Theme.surfaceRaised))
                    .foregroundStyle(selected ? Color.black : Theme.textSecondary)
                Text(s.title)
                    .font(.callout.weight(selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Theme.textPrimary : Theme.textSecondary)
                if let badge {
                    Text(badge.text)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(badge.attention ? Theme.warning : Theme.textTertiary)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 6).fill(selected ? Theme.surfaceRaised : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(KeyEquivalent(Character("\(s.number)")), modifiers: .command)
        .help("\(s.title) (⌘\(s.number))")
        .accessibilityLabel("Step \(s.number), \(s.title)" + (badge.map { ", \($0.text)" } ?? ""))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// What's waiting in each step.
    private func stepBadge(_ s: Step) -> (text: String, attention: Bool)? {
        switch s {
        case .footage:
            return items.isEmpty ? ("pick clips", true) : ("\(items.count)", false)
        case .log:
            guard !items.isEmpty else { return nil }
            if isFilm {
                let unsure = items.filter { $0.kind == .video && $0.effectiveSlateStatus == .needsReview }.count
                if unsure > 0 { return ("\(unsure) to check", true) }
                let circled = items.filter { $0.isCircled == true }.count
                return circled > 0 ? ("\(circled) circled", false) : nil
            }
            let flagged = items.filter { !$0.qualityFlags.isEmpty && $0.effectiveReviewState == .unreviewed }.count
            return flagged > 0 ? ("\(flagged) flagged", true) : nil
        case .sketch:
            let n = store.sketch(for: projectID).sections.count
            return n > 0 ? ("\(n) section\(n == 1 ? "" : "s")", false) : nil
        case .handOff:
            return nil
        }
    }
}

// MARK: - Step 1: Footage (pick what belongs in the project)

private struct FootageStepView: View {
    @EnvironmentObject private var store: LibraryStore
    let projectID: UUID

    enum Scope: String, CaseIterable, Identifiable {
        case all, included, excluded
        var id: String { rawValue }
    }
    @State private var scope: Scope?
    @State private var renamingSource: Source?
    @State private var renameText = ""

    private let columns = [GridItem(.adaptive(minimum: 140, maximum: 220), spacing: 8)]

    private var isFilm: Bool { store.project(projectID)?.type == .film }
    private var noun: String { isFilm ? "film" : "project" }
    private var allPool: [MediaItem] { store.poolItems(forProject: projectID) }
    private var memberCount: Int { store.items(inProject: projectID).count }
    /// Start on everything while nothing's picked; on the picks after that.
    private var effectiveScope: Scope { scope ?? (memberCount == 0 ? .all : .included) }

    private var offlineSources: Set<UUID> {
        Set(store.sources(ownedBy: projectID).filter { !$0.isAvailable }.map(\.id))
    }

    /// Clips on a disconnected drive sink to the end instead of mixing in.
    private var pool: [MediaItem] {
        let list: [MediaItem]
        switch effectiveScope {
        case .all: list = allPool
        case .included: list = store.items(inProject: projectID)
        case .excluded: list = allPool.filter { !$0.projectIDs.contains(projectID) }
        }
        let offline = offlineSources
        guard !offline.isEmpty else { return list }
        return list.filter { !offline.contains($0.sourceID) } + list.filter { offline.contains($0.sourceID) }
    }

    var body: some View {
        let pool = self.pool
        VStack(spacing: 0) {
            sourcesBar
            if !allPool.isEmpty { toolbar(pool) }
            if store.isIndexing { indexingLine }
            if allPool.isEmpty {
                firstRun
            } else if pool.isEmpty {
                emptyScope
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 8) {
                        ForEach(pool) { cell($0, ordered: pool) }
                    }
                    .padding(12)
                    .padding(.bottom, 56)
                }
            }
        }
        .background(Theme.background)
        .onAppear { store.setVisibleItems(pool.map(\.id)) }
        .onChange(of: pool.map(\.id)) { store.setVisibleItems($0) }
        .sheet(item: $renamingSource) { source in
            RenameSourceSheet(source: source, text: $renameText) { store.renameSource(source.id, to: $0) }
        }
    }

    // Sources: where the footage comes from.

    private var sourcesBar: some View {
        let sources = store.sources(ownedBy: projectID)
        return HStack(alignment: .center, spacing: 8) {
            Text("Sources").font(.caption.weight(.semibold)).foregroundStyle(Theme.textTertiary)
            FlowLayout(spacing: 6) {
                ForEach(sources) { source in
                    sourceChip(source)
                }
                Button { SourcePicker.present(into: store) } label: {
                    Label(sources.isEmpty ? "Add Footage…" : "Add Source…", systemImage: "plus")
                        .font(.caption)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(Capsule().strokeBorder(Theme.stroke))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.textSecondary)
                .help("Add a camera card or folder to this \(noun)")
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface)
        .overlay(alignment: .bottom) { Divider().overlay(Theme.stroke) }
    }

    private func sourceChip(_ source: Source) -> some View {
        HStack(spacing: 4) {
            Circle().fill(source.isAvailable ? Theme.online : Theme.offline).frame(width: 6, height: 6)
                .accessibilityHidden(true)
            Text(source.label).font(.caption)
            Text(source.isAvailable ? "\(source.indexedItemCount)" : "disconnected")
                .font(.caption2).foregroundStyle(Theme.textTertiary)
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(Capsule().fill(Theme.surfaceRaised))
        .foregroundStyle(source.isAvailable ? Theme.textPrimary : Theme.textTertiary)
        .accessibilityElement(children: .combine)
        .contextMenu {
            Button("Rename…") { renameText = source.label; renamingSource = source }
            Button("Reveal in Finder") { NSWorkspace.shared.reveal([source.url]) }
            Button("Re-index") { store.reindexSource(source.id) }.disabled(!source.isAvailable)
            Divider()
            // Detaches from this project; the folder and its files are untouched.
            Button("Remove from \(isFilm ? "Film" : "Project")", role: .destructive) {
                store.detachSource(source.id, fromProject: projectID)
            }
        }
        .help(sourceTooltip(source))
    }

    private func sourceTooltip(_ source: Source) -> String {
        var parts = [source.path, "\(source.indexedItemCount) clips"]
        let others = source.projectIDs.subtracting([projectID]).count
        if source.isGlobal { parts.append("also in the Library") }
        if others > 0 { parts.append("also in \(others) other project\(others == 1 ? "" : "s")") }
        if !source.isAvailable { parts.append("disconnected — plug the drive back in to see these clips") }
        return parts.joined(separator: " · ")
    }

    // Picking.

    private func toolbar(_ pool: [MediaItem]) -> some View {
        let notIn = allPool.count - memberCount
        let selectedOut = store.selection.filter { id in !(store.item(id)?.projectIDs.contains(projectID) ?? true) }
        let selectedIn = store.selection.subtracting(selectedOut)
        return HStack(spacing: 10) {
            Picker("Show", selection: Binding(get: { effectiveScope }, set: { scope = $0 })) {
                Text("In \(isFilm ? "Film" : "Project") (\(memberCount))").tag(Scope.included)
                Text("Not Added (\(max(0, notIn)))").tag(Scope.excluded)
                Text("All (\(allPool.count))").tag(Scope.all)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()

            Spacer(minLength: 8)

            if !selectedOut.isEmpty {
                Button {
                    store.addToFilm(selectedOut, projectID: projectID)
                    store.clearSelection()
                } label: { Label("Add \(selectedOut.count) to \(isFilm ? "Film" : "Project")", systemImage: "plus.circle.fill") }
                .buttonStyle(.borderedProminent).tint(Theme.accent).controlSize(.small)
            }
            if !selectedIn.isEmpty {
                Button {
                    store.removeItems(selectedIn, fromProject: projectID)
                    store.clearSelection()
                } label: { Label("Remove \(selectedIn.count)", systemImage: "minus.circle") }
                .buttonStyle(.bordered).controlSize(.small)
                .help("Take these out of the \(noun). The files stay where they are.")
            }
            if store.selection.isEmpty, notIn > 0 {
                Button {
                    store.addToFilm(Set(allPool.filter { !$0.projectIDs.contains(projectID) }.map(\.id)),
                                    projectID: projectID)
                } label: { Label("Add All \(notIn)", systemImage: "plus.square.on.square") }
                .buttonStyle(.bordered).controlSize(.small)
                .help("Bring every clip from these sources into the \(noun)")
            }
            if !store.selection.isEmpty {
                Button("Deselect") { store.clearSelection() }
                    .buttonStyle(.plain).foregroundStyle(Theme.textSecondary)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 7)
        .background(Theme.surfaceRaised)
        .overlay(alignment: .bottom) { Divider().overlay(Theme.stroke) }
    }

    private var indexingLine: some View {
        HStack(spacing: 8) {
            ProgressView(value: store.indexingProgress).frame(width: 120)
            Text(store.indexingStatusText.isEmpty ? "Finding clips…" : store.indexingStatusText)
                .font(.caption).foregroundStyle(Theme.textSecondary).lineLimit(1)
        }
        .padding(.horizontal, 14).padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface)
    }

    private func cell(_ item: MediaItem, ordered: [MediaItem]) -> some View {
        let included = item.projectIDs.contains(projectID)
        let offline = offlineSources.contains(item.sourceID)
        return MediaThumbnailView(item: item, isSelected: store.selection.contains(item.id))
            // In "All", clips not in the project recede so the picks read at a glance.
            .opacity(offline ? 0.35 : (effectiveScope == .all && !included ? 0.5 : 1))
            .overlay {
                if offline {
                    Label("Drive disconnected", systemImage: "externaldrive.badge.xmark")
                        .font(.caption2).padding(.horizontal, 6).padding(.vertical, 3)
                        .background(.black.opacity(0.6), in: Capsule())
                        .foregroundStyle(.white)
                }
            }
            .mediaDragSource(itemID: item.id, orderedIDs: ordered.map(\.id), store: store)
            .overlay(alignment: .bottomTrailing) {
                // One click to include / exclude (sits above the drag surface).
                Button {
                    if included { store.removeItems([item.id], fromProject: projectID) }
                    else { store.addToFilm([item.id], projectID: projectID) }
                } label: {
                    Image(systemName: included ? "checkmark.circle.fill" : "plus.circle")
                        .font(.title3)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(included ? Theme.background : Color.white,
                                         included ? Theme.online : Color.black.opacity(0.55))
                        .padding(6)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .padding(.bottom, 18)
                .help(included ? "In the \(noun) — click to remove" : "Add to the \(noun)")
                .accessibilityLabel(included ? "Remove \(item.displayName) from the \(noun)"
                                             : "Add \(item.displayName) to the \(noun)")
            }
            .contextMenu {
                if included {
                    Button("Remove from \(isFilm ? "Film" : "Project")") {
                        store.removeItems(store.selection.contains(item.id) ? store.selection : [item.id],
                                          fromProject: projectID)
                    }
                } else {
                    Button("Add to \(isFilm ? "Film" : "Project")") {
                        store.addToFilm(store.selection.contains(item.id) ? store.selection : [item.id],
                                        projectID: projectID)
                    }
                }
                Divider()
                MediaContextMenu(item: item, showsMembership: false)
            }
    }

    private var firstRun: some View {
        VStack(spacing: 14) {
            Image(systemName: "sdcard").font(.system(size: 40)).foregroundStyle(Theme.textTertiary)
            Text("Bring in the footage you shot").font(.title3.weight(.semibold)).foregroundStyle(Theme.textPrimary)
            Text("Choose the camera card or the folder you copied it to. The Vault only reads your files — "
                 + "it never moves, renames or changes them.")
                .font(.callout).foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center).frame(maxWidth: 420)
            Button { SourcePicker.present(into: store) } label: {
                Label("Add Footage…", systemImage: "plus.rectangle.on.folder").padding(.horizontal, 4)
            }
            .buttonStyle(.borderedProminent).tint(Theme.accent).controlSize(.large)
            Text("Or drop a folder on the sidebar.").font(.caption).foregroundStyle(Theme.textTertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyScope: some View {
        VStack(spacing: 10) {
            Image(systemName: effectiveScope == .excluded ? "checkmark.circle" : "square.grid.2x2")
                .font(.system(size: 34)).foregroundStyle(Theme.textTertiary)
            Text(effectiveScope == .excluded
                 ? "Every clip from these sources is in the \(noun)"
                 : "Nothing picked yet")
                .foregroundStyle(Theme.textSecondary)
            if effectiveScope == .included {
                Text("Click ⊕ on a clip, or select several and choose Add.")
                    .font(.caption).foregroundStyle(Theme.textTertiary)
                Button("Show All Clips") { scope = .all }.buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Step 2 (non-film): flagged clips and content

private struct NonFilmLogView: View {
    @EnvironmentObject private var store: LibraryStore
    let projectID: UUID

    enum Tab: String, CaseIterable, Identifiable {
        case flagged = "Flagged", content = "By Content"
        var id: String { rawValue }
    }
    @State private var tab: Tab = .flagged
    @AppStorage("filmToolsTipDismissed") private var tipDismissed = false

    private var items: [MediaItem] { store.items(inProject: projectID) }

    var body: some View {
        VStack(spacing: 0) {
            if !tipDismissed { filmTip }
            HStack {
                Picker("Show", selection: $tab) {
                    ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer()
            }
            .padding(.horizontal, 14).padding(.vertical, 7)
            .background(Theme.surfaceRaised)
            .overlay(alignment: .bottom) { Divider().overlay(Theme.stroke) }
            switch tab {
            case .flagged: FlaggedTriageView(projectID: projectID, items: items)
            case .content: ContentGroupView(items: items)
            }
        }
    }

    /// Films get scenes & takes; say so where a filmmaker would look for it.
    private var filmTip: some View {
        HStack(spacing: 10) {
            Image(systemName: "film").foregroundStyle(Theme.textSecondary)
            Text("Shooting a film? Film tools read each clip's slate and callout into scenes and takes.")
                .font(.callout).foregroundStyle(Theme.textSecondary)
            Spacer(minLength: 8)
            Button("Turn On Film Tools") { store.setProjectType(projectID, to: .film) }
                .buttonStyle(.bordered).controlSize(.small)
            Button { tipDismissed = true } label: { Image(systemName: "xmark") }
                .buttonStyle(.plain).foregroundStyle(Theme.textTertiary)
                .accessibilityLabel("Dismiss")
                .help("Dismiss")
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(Theme.surface)
        .overlay(alignment: .bottom) { Divider().overlay(Theme.stroke) }
    }
}

// MARK: - Flagged triage

private struct FlaggedTriageView: View {
    @EnvironmentObject private var store: LibraryStore
    let projectID: UUID
    let items: [MediaItem]

    @State private var state: ReviewState = .unreviewed

    private var flagged: [MediaItem] {
        items.filter { !$0.qualityFlags.isEmpty && $0.effectiveReviewState == state }
            .sorted { a, b in
                let am = a.qualityFlags.contains { $0.isMistake }
                let bm = b.qualityFlags.contains { $0.isMistake }
                if am != bm { return am }               // likely mistakes first
                return a.qualityFlags.count > b.qualityFlags.count
            }
    }

    private func count(_ s: ReviewState) -> Int {
        items.filter { !$0.qualityFlags.isEmpty && $0.effectiveReviewState == s }.count
    }

    var body: some View {
        let list = flagged
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Picker("Flagged", selection: $state) {
                    Text("To Review (\(count(.unreviewed)))").tag(ReviewState.unreviewed)
                    Text("Kept (\(count(.approved)))").tag(ReviewState.approved)
                    Text("Discarded (\(count(.discarded)))").tag(ReviewState.discarded)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer()
                if !store.selection.isEmpty { triageActions }
            }
            .padding(.horizontal, 14).padding(.vertical, 7)
            .overlay(alignment: .bottom) { Divider().overlay(Theme.stroke) }

            if list.isEmpty {
                emptyState
            } else {
                List(list, selection: $store.selection) { item in
                    FlaggedRow(item: item, isSelected: store.selection.contains(item.id),
                               onToggle: { store.handleSelect(item.id, in: list.map(\.id)) })
                        .contextMenu { MediaContextMenu(item: item) }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
            }
        }
        .background(Theme.background)
    }

    @ViewBuilder
    private var emptyState: some View {
        let checked = store.checkedCount(Set(items.map(\.id)))
        VStack(spacing: 10) {
            if checked == 0 {
                // "No flags" would be a lie before the footage has been checked.
                Image(systemName: "clock").font(.system(size: 36)).foregroundStyle(Theme.textTertiary)
                Text("Not checked yet").foregroundStyle(Theme.textSecondary)
                Text("Read Footage (top right) looks for blur, shake, dark shots and accidental recordings.")
                    .font(.caption).foregroundStyle(Theme.textTertiary)
            } else if state == .unreviewed {
                Image(systemName: "checkmark.seal").font(.system(size: 36)).foregroundStyle(Theme.online)
                Text("Nothing left to review").foregroundStyle(Theme.textSecondary)
                Text("\(checked) of \(items.count) clips checked.").font(.caption).foregroundStyle(Theme.textTertiary)
            } else {
                Text(state == .approved ? "No kept clips" : "No discarded clips").foregroundStyle(Theme.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var triageActions: some View {
        HStack(spacing: 10) {
            Text("\(store.selection.count) selected").font(.callout).foregroundStyle(Theme.textSecondary)
            if state != .approved {
                Button { act(.approved) } label: { Label("Keep", systemImage: "checkmark.circle") }
            }
            if state != .discarded {
                Button { act(.discarded) } label: { Label("Discard", systemImage: "trash.slash") }
                    .help("Hide from the project's hand-off. The file is never deleted.")
            }
            if state != .unreviewed {
                Button { act(.unreviewed) } label: { Label("Back to Review", systemImage: "arrow.uturn.backward") }
            }
        }
        .buttonStyle(.bordered).controlSize(.small)
    }

    private func act(_ s: ReviewState) {
        store.setReviewState(s, for: store.selection)
        store.clearSelection()
    }
}

private struct FlaggedRow: View {
    @EnvironmentObject private var store: LibraryStore
    let item: MediaItem
    let isSelected: Bool
    let onToggle: () -> Void
    @State private var thumb: NSImage?

    var body: some View {
        HStack(spacing: 12) {
            // One-click multi-select for triage (plain row clicks select one).
            Button(action: onToggle) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? Theme.accent : Theme.textTertiary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isSelected ? "Deselect \(item.displayName)" : "Select \(item.displayName)")
            Group {
                if let thumb {
                    Image(nsImage: thumb).resizable().scaledToFill()
                } else { ShimmerView() }
            }
            .frame(width: 72, height: 48)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .opacity(item.isDiscarded ? 0.4 : 1)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(item.displayName).foregroundStyle(Theme.textPrimary).lineLimit(1)
                    if item.hasDisplayName {
                        Text(item.filename).font(.caption).foregroundStyle(Theme.textTertiary).lineLimit(1)
                    }
                }
                FlowLayout(spacing: 4) {
                    ForEach(Array(item.qualityFlags).sorted { $0.rawValue < $1.rawValue }, id: \.self) { flag in
                        Label(flag.displayName, systemImage: flag.symbolName)
                            .font(.caption2)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule().fill((flag.isMistake ? Theme.danger : Theme.warning).opacity(0.2)))
                            .foregroundStyle(Theme.textPrimary)
                    }
                }
            }
            Spacer()
            Text(item.formattedDuration ?? item.captureDate?.shortDate ?? "")
                .font(.caption).foregroundStyle(Theme.textTertiary)
        }
        .padding(.vertical, 4)
        .task(id: item.id) { thumb = await ThumbnailService.shared.thumbnail(for: item) }
    }
}

// MARK: - Content grouping

private struct ContentGroupView: View {
    @EnvironmentObject private var store: LibraryStore
    let items: [MediaItem]

    private let columns = [GridItem(.adaptive(minimum: 130, maximum: 200), spacing: 8)]

    private var groups: [(tag: ContentTag, items: [MediaItem])] {
        ContentTag.allCases.compactMap { tag in
            let matching = items.filter { $0.effectiveContentTags.contains(tag) }
            return matching.isEmpty ? nil : (tag, matching)
        }
    }

    var body: some View {
        let groups = self.groups
        if groups.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "tag.slash").font(.system(size: 40)).foregroundStyle(Theme.textTertiary)
                Text("No content tags yet").foregroundStyle(Theme.textSecondary)
                Text("Read Footage sorts clips into talking heads, B-roll, wide shots and more on this Mac. Claude can add richer tags (⋯ menu).")
                    .font(.caption).foregroundStyle(Theme.textTertiary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20, pinnedViews: [.sectionHeaders]) {
                    ForEach(groups, id: \.tag) { group in
                        Section {
                            LazyVGrid(columns: columns, spacing: 8) {
                                ForEach(group.items) { item in
                                    MediaThumbnailView(item: item, isSelected: store.selection.contains(item.id))
                                        .mediaDragSource(itemID: item.id,
                                                         orderedIDs: group.items.map(\.id), store: store)
                                        .contextMenu { MediaContextMenu(item: item) }
                                }
                            }
                            .padding(.horizontal, 16)
                        } header: {
                            HStack(spacing: 8) {
                                Label(group.tag.displayName, systemImage: group.tag.symbolName)
                                    .font(.headline).foregroundStyle(Theme.textPrimary)
                                Spacer()
                                Text("\(group.items.count)").font(.caption).foregroundStyle(Theme.textTertiary)
                            }
                            .padding(.horizontal, 16).padding(.vertical, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Theme.background.opacity(0.96))
                        }
                    }
                }
                .padding(.vertical, 12)
            }
        }
    }
}

