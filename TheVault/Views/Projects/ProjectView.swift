//
//  ProjectView.swift
//  The Vault
//
//  A project is a few steps, in the order the work happens before the edit:
//
//   1 Footage  — add the card/folder, pick what belongs in the project.
//   2 Log      — films: scenes & takes (fix only what the machine is unsure
//                of). Other projects: flagged clips + content.
//   3 Selects  — films only: scene by scene, choose between the takes.
//   4 Sketch   — block out the cut.
//   5 Hand Off — a file your editor opens, or renamed copies.
//
//  ⌘1–⌘5 (⌘1–⌘4 for non-film projects, which have no Selects) jump between
//  steps; the project remembers the step you were on.
//

import SwiftUI
import AppKit

struct ProjectView: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var settings: AppSettings
    let projectID: UUID

    enum Step: String, CaseIterable, Identifiable {
        case footage, log, selects, sketch, handOff
        var id: String { rawValue }
        var title: String {
            switch self {
            case .footage: return "Footage"
            case .log: return "Log"
            case .selects: return "Selects"
            case .sketch: return "Sketch"
            case .handOff: return "Hand Off"
            }
        }
    }

    @State private var step: Step = .footage
    @State private var projectAction: ProjectAction?
    @State private var confirmClear = false
    @State private var aiSend: AISend?

    private var project: Project? { store.project(projectID) }
    private var isFilm: Bool { project?.type == .film }
    private var items: [MediaItem] { store.items(inProject: projectID) }
    private var noun: String { isFilm ? "film" : "project" }
    /// Selects is for films: other projects have no scenes and takes to choose between.
    private var steps: [Step] { isFilm ? Step.allCases : Step.allCases.filter { $0 != .selects } }
    private func number(_ s: Step) -> Int { (steps.firstIndex(of: s) ?? 0) + 1 }

    var body: some View {
        VStack(spacing: 0) {
            // The header is drawn over this space so it can hold the step's buttons.
            Color.clear.frame(height: Theme.headerHeight)
            if let error = store.enhancementError {
                NoticeLine(error, tone: Theme.danger)
            }
            content
        }
        .overlayPreferenceValue(StepActionsKey.self, alignment: .top) { actions in
            header(actions?.view)
        }
        .background(Theme.background)
        .projectActions($projectAction)
        .aiConsent($aiSend)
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
            Text("Your sources and footage stay exactly as they are. This only clears which clips are in the \(noun), so you can pick again. Edit ▸ Undo puts them back.")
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
        case .selects:
            if items.isEmpty { needsFootage("Selects lines up the takes of each scene in this \(noun).") }
            else if isFilm { SelectsView(projectID: projectID, openLog: { step = .log }) }
            else { NonFilmLogView(projectID: projectID) }
        case .sketch:
            if items.isEmpty { needsFootage("The Sketch is built from the clips in this \(noun).") }
            else { SketchView(projectID: projectID) }
        case .handOff:
            HandOffView(projectID: projectID, openLog: { step = .log })
        }
    }

    private func needsFootage(_ detail: String) -> some View {
        VStack(spacing: 10) {
            Text("No clips in this \(noun) yet").font(.headline).foregroundStyle(Theme.textSecondary)
            Text(detail).font(.callout).foregroundStyle(Theme.textTertiary)
            KeyButton("Go to Footage", shortcut: Shortcut("1"), role: .standalone, registersShortcut: false) {
                step = .footage
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Header — name, the four steps, and the current step's buttons

    private func header(_ actions: AnyView?) -> some View {
        PageHeader {
            HStack(spacing: 18) {
                Text(project?.name ?? "")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .help(project.map(subtitle) ?? "")
                HStack(spacing: 0) {
                    ForEach(steps) { stepTab($0) }
                }
            }
        } trailing: {
            if let actions { actions }
            moreMenu
        }
    }

    private func subtitle(_ project: Project) -> String {
        let sources = store.sources(ownedBy: projectID).count
        return "\(project.type.displayName) · \(items.count) clip\(items.count == 1 ? "" : "s") · "
            + "\(sources) source\(sources == 1 ? "" : "s")"
    }

    private var moreMenu: some View {
        IconMenu(systemImage: "ellipsis", label: "Project actions") {
            if let project { ProjectMenuItems(project: project, pending: $projectAction) }
            Divider()
            let candidates = store.enrichmentCandidates(Set(items.map(\.id))).count
            let ai = settings.providerName(for: .tagging)
            Button(store.isEnhancing ? "Tagging with \(ai)…" : "Tag Content with \(ai) (\(candidates))…") {
                Task {
                    guard let config = await settings.aiConfig(for: .tagging) else { return }
                    AIConsent.request(AISend(to: config,
                        what: "up to 3 small frames from each of \(candidates) clip\(candidates == 1 ? "" : "s")") {
                        store.enhanceItems(Set(items.map(\.id)), ai: config)
                    }, pending: $aiSend)
                }
            }
            .disabled(!settings.isReady(.tagging) || store.isEnhancing || candidates == 0)
            Button("Remove All Clips from \(isFilm ? "Film" : "Project")…") { confirmClear = true }
                .disabled(items.isEmpty)
        }
    }

    private func stepTab(_ s: Step) -> some View {
        let selected = step == s
        let badge = stepBadge(s)
        return Button { step = s } label: {
            HStack(spacing: 6) {
                Text(s.title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(selected ? Theme.textPrimary : Theme.textTertiary)
                if let badge {
                    Text(badge).font(.system(size: 11).monospacedDigit()).foregroundStyle(Theme.warning)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: Theme.headerHeight)
            .overlay(alignment: .bottom) {
                if selected {
                    UnevenRoundedRectangleCompat()
                        .fill(Theme.accent)
                        .frame(height: 2)
                        .padding(.horizontal, 10)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(KeyEquivalent(Character("\(number(s))")), modifiers: .command)
        .help("\(s.title) (⌘\(number(s)))")
        .accessibilityLabel("\(s.title)" + (badge.map { ", \($0)" } ?? ""))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// Only what needs attention gets a label on a step.
    private func stepBadge(_ s: Step) -> String? {
        switch s {
        case .footage:
            return items.isEmpty ? "pick clips" : nil
        case .log:
            guard !items.isEmpty else { return nil }
            if isFilm {
                let unsure = items.filter { $0.kind == .video && $0.effectiveSlateStatus == .needsReview }.count
                return unsure > 0 ? "\(unsure) to check" : nil
            }
            let flagged = items.filter { !$0.qualityFlags.isEmpty && $0.effectiveReviewState == .unreviewed }.count
            return flagged > 0 ? "\(flagged) flagged" : nil
        case .selects, .sketch, .handOff:
            return nil
        }
    }
}

/// The step underline: square at the bottom, softly rounded on top.
private struct UnevenRoundedRectangleCompat: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let r = min(1.5, rect.height)
        p.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        p.addQuadCurve(to: CGPoint(x: rect.minX + r, y: rect.minY), control: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + r), control: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.closeSubpath()
        return p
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
    @State private var confirmAddAll: Set<UUID>?
    @State private var renamingSource: Source?
    @State private var renameText = ""

    private let columns = [GridItem(.adaptive(minimum: 160, maximum: 260), spacing: 10)]

    private var isFilm: Bool { store.project(projectID)?.type == .film }
    private var noun: String { isFilm ? "film" : "project" }
    private var Noun: String { isFilm ? "Film" : "Project" }
    private var sources: [Source] { store.sources(ownedBy: projectID) }
    private var allPool: [MediaItem] { store.poolItems(forProject: projectID) }
    private var memberCount: Int { store.items(inProject: projectID).count }
    /// Start on everything while nothing's picked; on the picks after that.
    private var effectiveScope: Scope { scope ?? (memberCount == 0 ? .all : .included) }

    private var offlineSources: Set<UUID> { Set(sources.filter { !$0.isAvailable }.map(\.id)) }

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

    /// What the primary button adds: the selected clips that aren't in yet,
    /// or (with nothing selected) everything that isn't.
    private var toAdd: Set<UUID> {
        let selectedOut = store.selection.filter { id in !(store.item(id)?.projectIDs.contains(projectID) ?? true) }
        if !store.selection.isEmpty { return selectedOut }
        return Set(allPool.filter { !$0.projectIDs.contains(projectID) }.map(\.id))
    }

    var body: some View {
        let pool = self.pool
        VStack(spacing: 0) {
            if !allPool.isEmpty { contextBar }
            ForEach(sources.filter { !$0.isAvailable }) { source in
                if source.needsAccess {
                    NoticeLine(text: "macOS needs you to pick “\(source.label)” again before The Vault can read it. You're seeing saved frames.",
                               dot: Theme.warning) {
                        Button("Locate…") { SourcePicker.relocate(source, into: store) }.buttonStyle(.quiet)
                    }
                } else {
                    NoticeLine(text: "\(source.label) is disconnected. You're seeing saved frames; plug it in, or locate a copy of its folder.",
                               dot: Theme.offline) {
                        Button("Locate…") { SourcePicker.relocate(source, into: store) }.buttonStyle(.quiet)
                    }
                }
            }
            if store.isIndexing { indexingLine }
            if allPool.isEmpty {
                firstRun
            } else if pool.isEmpty {
                emptyScope
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 10) {
                        ForEach(pool) { cell($0, ordered: pool) }
                    }
                    .padding(16)
                    .padding(.bottom, 40)
                }
            }
        }
        .background(Theme.background)
        .stepActions { actions }
        .confirmationDialog("Add all \(confirmAddAll?.count ?? 0) clips to the \(noun)?",
                            isPresented: Binding(get: { confirmAddAll != nil }, set: { if !$0 { confirmAddAll = nil } }),
                            titleVisibility: .visible) {
            Button("Add \(confirmAddAll?.count ?? 0) Clips") {
                if let ids = confirmAddAll { store.addToFilm(ids, projectID: projectID) }
                confirmAddAll = nil
            }
            Button("Cancel", role: .cancel) { confirmAddAll = nil }
        } message: {
            Text("Every clip from these sources that isn't in the \(noun) yet. To pick some, select them first. Edit ▸ Undo takes them out again.")
        }
        .onAppear { store.setVisibleItems(pool.map(\.id)) }
        .onChange(of: pool.map(\.id)) { store.setVisibleItems($0) }
        .sheet(item: $renamingSource) { source in
            RenameSourceSheet(source: source, text: $renameText) { store.renameSource(source.id, to: $0) }
        }
    }

    private var actions: some View {
        let add = toAdd
        let selectedIn = store.selection.filter { store.item($0)?.projectIDs.contains(projectID) ?? false }
        return Tray {
            if !selectedIn.isEmpty {
                KeyButton("Remove \(selectedIn.count)", shortcut: Shortcut(.delete),
                          help: "Take these out of the \(noun). The files stay where they are. (⌘⌫)") {
                    store.removeItems(selectedIn, fromProject: projectID)
                    store.clearSelection()
                }
            }
            KeyButton(sources.isEmpty ? "Add Footage…" : "Add Source…", shortcut: Shortcut("o"),
                      role: sources.isEmpty ? .primary : .secondary, registersShortcut: false,
                      help: "Add a camera card or folder to this \(noun) (⌘O)") {
                SourcePicker.present(into: store)
            }
            if !add.isEmpty {
                KeyButton("Add \(add.count) to \(Noun)", shortcut: Shortcut(.return), role: .primary,
                          help: store.selection.isEmpty
                            ? "Bring every clip from these sources into the \(noun) (⌘↩)"
                            : "Add the selected clips to the \(noun) (⌘↩)") {
                    // Adding everything at once is easy to do by accident; ask when it's a lot.
                    if store.selection.isEmpty && add.count > 25 {
                        confirmAddAll = add
                    } else {
                        store.addToFilm(add, projectID: projectID)
                        store.clearSelection()
                    }
                }
            }
        }
    }

    // Scope, then where the footage comes from.

    private var contextBar: some View {
        let notIn = max(0, allPool.count - memberCount)
        return ContextBar {
            Picker("Show", selection: Binding(get: { effectiveScope }, set: { scope = $0 })) {
                Text("In \(Noun)  \(memberCount)").tag(Scope.included)
                Text("Not Added  \(notIn)").tag(Scope.excluded)
                Text("All  \(allPool.count)").tag(Scope.all)
            }
            .pickerStyle(.segmented).labelsHidden().controlSize(.small).fixedSize()
            if !store.selection.isEmpty {
                Text("\(store.selection.count) selected")
                Button("Deselect") { store.clearSelection() }.buttonStyle(.quiet)
            }
        } trailing: {
            ForEach(sources) { sourceMenu($0) }
        }
    }

    private func sourceMenu(_ source: Source) -> some View {
        Menu {
            Button("Rename…") { renameText = source.label; renamingSource = source }
            Button("Reveal in Finder") { NSWorkspace.shared.reveal([source.url]) }
            Button("Re-index") { store.reindexSource(source.id) }.disabled(!source.isAvailable)
            if !source.isAvailable {
                Button("Locate Folder…") { SourcePicker.relocate(source, into: store) }
            }
            Divider()
            // Detaches from this project; the folder and its files are untouched.
            Button("Remove from \(Noun)", role: .destructive) {
                store.detachSource(source.id, fromProject: projectID)
            }
        } label: {
            HStack(spacing: 6) {
                Circle().fill(source.isAvailable ? Theme.online : Theme.offline).frame(width: 6, height: 6)
                Text(source.label).lineLimit(1)
            }
            .font(.system(size: 12, weight: .medium))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .foregroundStyle(Theme.textSecondary)
        .help(sourceTooltip(source))
    }

    private func sourceTooltip(_ source: Source) -> String {
        var parts = [source.path, "\(source.indexedItemCount) clips"]
        let others = source.projectIDs.subtracting([projectID]).count
        if source.isGlobal { parts.append("also in the Library") }
        if others > 0 { parts.append("also in \(others) other project\(others == 1 ? "" : "s")") }
        if source.needsAccess { parts.append("needs access — choose Locate Folder…") }
        else if !source.isAvailable { parts.append("disconnected") }
        return parts.joined(separator: " · ")
    }

    private var indexingLine: some View {
        HStack(spacing: 8) {
            ProgressView(value: store.indexingProgress).frame(width: 120)
            Text(store.indexingStatusText.isEmpty ? "Finding clips…" : store.indexingStatusText)
                .font(.caption).foregroundStyle(Theme.textSecondary).lineLimit(1)
        }
        .padding(.horizontal, 16).padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface)
    }

    private func cell(_ item: MediaItem, ordered: [MediaItem]) -> some View {
        let included = item.projectIDs.contains(projectID)
        let offline = offlineSources.contains(item.sourceID)
        return MediaThumbnailView(item: item, isSelected: store.selection.contains(item.id))
            // In "All", clips not in the project recede so the picks read at a glance.
            .opacity(offline ? 0.55 : (effectiveScope == .all && !included ? 0.45 : 1))
            .mediaDragSource(itemID: item.id, orderedIDs: ordered.map(\.id), store: store)
            .overlay(alignment: .topTrailing) {
                // Add / remove: always shown while picking, on hover otherwise.
                if effectiveScope != .included || !included {
                    Button {
                        if included { store.removeItems([item.id], fromProject: projectID) }
                        else { store.addToFilm([item.id], projectID: projectID) }
                    } label: {
                        Image(systemName: included ? "checkmark.circle.fill" : "plus.circle.fill")
                            .font(.system(size: 17))
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(included ? Theme.background : Color.white,
                                             included ? Theme.online : Color.black.opacity(0.55))
                            .padding(5)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help(included ? "In the \(noun). Click to remove" : "Add to the \(noun)")
                    .accessibilityLabel(included ? "Remove \(item.displayName) from the \(noun)"
                                                 : "Add \(item.displayName) to the \(noun)")
                }
            }
            .contextMenu {
                if included {
                    Button("Remove from \(Noun)") {
                        store.removeItems(store.selection.contains(item.id) ? store.selection : [item.id],
                                          fromProject: projectID)
                    }
                } else {
                    Button("Add to \(Noun)") {
                        store.addToFilm(store.selection.contains(item.id) ? store.selection : [item.id],
                                        projectID: projectID)
                    }
                }
                Divider()
                MediaContextMenu(item: item, showsMembership: false)
            }
    }

    private var firstRun: some View {
        VStack(spacing: 10) {
            Text("Bring in the footage you shot").font(.title3.weight(.semibold)).foregroundStyle(Theme.textPrimary)
            Text("Choose the camera card, or the folder you copied it to. The Vault only reads your files; "
                 + "it never moves, renames or changes them.")
                .font(.callout).foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center).frame(maxWidth: 420)
            Text("Add Footage… (⌘O), or drop a folder on the sidebar.")
                .font(.caption).foregroundStyle(Theme.textTertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyScope: some View {
        VStack(spacing: 10) {
            Text(effectiveScope == .excluded
                 ? "Every clip from these sources is in the \(noun)"
                 : "Nothing picked yet")
                .foregroundStyle(Theme.textSecondary)
            if effectiveScope == .included {
                Text("Add clips from All, or add everything with ⌘↩.")
                    .font(.caption).foregroundStyle(Theme.textTertiary)
                Button("Show All Clips") { scope = .all }.buttonStyle(.quiet)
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
        let ids = Set(items.map(\.id))
        VStack(spacing: 0) {
            ContextBar {
                Picker("Show", selection: $tab) {
                    ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().controlSize(.small).fixedSize()
            } trailing: { EmptyView() }
            if !tipDismissed { filmTip }
            switch tab {
            case .flagged: FlaggedTriageView(projectID: projectID, items: items)
            case .content: ContentGroupView(items: items)
            }
        }
        .stepActions {
            if ReadFootageButton.isShown(store, ids: ids, film: false) {
                Tray { ReadFootageButton(ids: ids, film: false) }
            }
        }
    }

    /// Films get scenes & takes; say so where a filmmaker would look for it.
    private var filmTip: some View {
        NoticeLine(text: "Shooting a film? Film tools read each clip's slate and callout into scenes and takes.") {
            Button("Turn On Film Tools") { store.setProjectType(projectID, to: .film) }.buttonStyle(.quiet)
            Button { tipDismissed = true } label: { Image(systemName: "xmark") }
                .buttonStyle(IconButtonStyle(size: 22))
                .accessibilityLabel("Dismiss")
                .help("Dismiss")
        }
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
            .padding(.horizontal, 16).padding(.vertical, 7)
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.stroke).frame(height: 1) }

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
                Text("Read Footage (⌘R) looks for blur, shake, dark shots and accidental recordings.")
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
        HStack(spacing: 6) {
            Text("\(store.selection.count) selected").font(.caption).foregroundStyle(Theme.textTertiary)
            if state != .approved { Button("Keep") { act(.approved) } }
            if state != .discarded {
                Button("Discard") { act(.discarded) }
                    .help("Hide from the project's hand-off. The file is never deleted.")
            }
            if state != .unreviewed { Button("Back to Review") { act(.unreviewed) } }
        }
        .buttonStyle(.quiet)
    }

    private func act(_ s: ReviewState) {
        store.setReviewState(s, for: store.selection)
        store.clearSelection()
    }
}

private struct FlaggedRow: View {
    @ObservedObject private var accessEpoch = AccessEpoch.shared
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
        .task(id: "\(item.id)|\(accessEpoch.value)") { thumb = await ThumbnailService.shared.thumbnail(for: item) }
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
                Text("Read Footage sorts clips into talking heads, B-roll, wide shots and more on this Mac. With an AI key, Tag Content adds richer tags (⋯ menu).")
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


// MARK: - Read Footage

/// The Log step's own action: the free, on-device read (quality check, plus
/// slates in a film). While it runs, the button becomes its progress.
struct ReadFootageButton: View {
    @EnvironmentObject private var store: LibraryStore
    let ids: Set<UUID>
    let film: Bool

    static func isShown(_ store: LibraryStore, ids: Set<UUID>, film: Bool) -> Bool {
        store.isReadingFootage || !store.unreadItems(ids, film: film).isEmpty
    }

    var body: some View {
        if store.isReadingFootage {
            let p = store.isDetectingSlates ? store.slateProgress : store.analysisProgress
            HStack(spacing: 9) {
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.background.opacity(0.22))
                    Capsule().fill(Theme.background).frame(width: 56 * max(0.04, min(1, p)))
                }
                .frame(width: 56, height: 3)
                Text(store.isDetectingSlates ? "Reading slates" : "Checking footage")
            }
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Theme.background)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.accent))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(store.isDetectingSlates ? "Reading slates" : "Checking footage")
            .accessibilityValue("\(Int(p * 100)) percent")
        } else {
            let unread = store.unreadItems(ids, film: film).count
            KeyButton("Read Footage (\(unread))", shortcut: Shortcut("r"), role: .primary,
                      help: film
                        ? "Read \(unread) clip(s) on this Mac: slates, callouts and a quality check. Free; nothing is uploaded. (⌘R)"
                        : "Check \(unread) clip(s) on this Mac for quality problems and content. Free; nothing is uploaded. (⌘R)") {
                store.readFootage(ids, film: film)
            }
        }
    }
}
