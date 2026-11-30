//
//  HomeView.swift
//  The Vault
//
//  Projects-first landing screen. The first choice is the project you were
//  last working in; then start a new one, open another, or browse the whole
//  library.
//

import SwiftUI
import AppKit

struct HomeView: View {
    @EnvironmentObject private var store: LibraryStore
    @State private var showNewProject = false
    @State private var browsingProjects = false

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            if browsingProjects {
                ProjectBrowseView(onBack: { browsingProjects = false })
            } else {
                menu
            }
        }
        .sheet(isPresented: $showNewProject) { NewProjectSheet() }
        .onReceive(NotificationCenter.default.publisher(for: .vaultShowNewProject)) { _ in
            browsingProjects = false
            showNewProject = true
        }
        // An (invisible) toolbar region, so the traffic lights sit where they do
        // on every other page instead of in the window's corner.
        .toolbar { ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1) } }
    }

    private var menu: some View {
        VStack(spacing: 28) {
            VStack(spacing: 6) {
                Image(systemName: "film.stack")
                    .font(.system(size: 44))
                    .foregroundStyle(Theme.textSecondary)
                    .accessibilityHidden(true)
                Text("The Vault")
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(Theme.textPrimary)
                Text("Sort, log and hand off your shoot — before the edit.")
                    .font(.callout)
                    .foregroundStyle(Theme.textTertiary)
            }

            VStack(spacing: 12) {
                // The one obvious next step: pick up where you left off.
                if let last = store.lastProject {
                    HomeButton(title: "Continue “\(last.name)”",
                               subtitle: continueSubtitle(last),
                               symbol: last.type.symbolName,
                               prominent: true) { open(last) }
                        .keyboardShortcut(.defaultAction)
                }

                HomeButton(title: "New Project",
                           subtitle: "Add a camera card or folder and start logging",
                           symbol: "plus.rectangle.on.folder",
                           prominent: store.lastProject == nil) { showNewProject = true }
                    .keyboardShortcut("n", modifiers: .command)

                if !store.projects.isEmpty {
                    HomeButton(title: "All Projects",
                               subtitle: "\(store.projects.count) project\(store.projects.count == 1 ? "" : "s")",
                               symbol: "square.grid.2x2") { browsingProjects = true }
                }

                HomeButton(title: "Library",
                           subtitle: "Browse every clip you've added, outside projects",
                           symbol: "photo.stack") {
                    store.sidebarSelection = .allMedia
                    store.route = .browser
                }
            }
            .frame(width: 400)

            Button {
                TutorialPrompt.show(onNewProject: { showNewProject = true })
            } label: {
                Label("Take the tour", systemImage: "questionmark.circle")
            }
            .buttonStyle(.quiet)
            .help("A two-minute walkthrough of The Vault")
        }
        .padding(40)
    }

    private func continueSubtitle(_ project: Project) -> String {
        var parts = [project.type.displayName, "\(project.itemCount) clip\(project.itemCount == 1 ? "" : "s")"]
        if let step = store.lastStep(for: project.id).flatMap(ProjectView.Step.init(rawValue:)) {
            parts.append("on \(step.title)")
        }
        return parts.joined(separator: " · ")
    }

    private func open(_ project: Project) {
        store.sidebarSelection = .project(project.id)
        store.route = .browser
    }
}

private struct HomeButton: View {
    let title: String
    let subtitle: String
    let symbol: String
    var prominent: Bool = false
    var disabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.title2)
                    .frame(width: 30)
                    .foregroundStyle(prominent ? Theme.background : Theme.textSecondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(subtitle).font(.caption)
                        .foregroundStyle(prominent ? Theme.background.opacity(0.7) : Theme.textTertiary)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption).opacity(0.5)
            }
            .padding(.horizontal, 16).padding(.vertical, 14)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                    .fill(prominent ? Theme.accent : Theme.surface)
            )
            .foregroundStyle(prominent ? Theme.background : Theme.textPrimary)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.45 : 1)
    }
}

/// Grid of existing projects to pick from.
private struct ProjectBrowseView: View {
    @EnvironmentObject private var store: LibraryStore
    let onBack: () -> Void
    @State private var projectAction: ProjectAction?
    @State private var showNewProject = false

    /// Most recently edited first.
    private var projects: [Project] { store.projects.sorted { $0.updatedAt > $1.updatedAt } }

    // Packed, left-aligned adaptive grid: more columns on wider windows, tight
    // even gaps, no oversized cards.
    private let columns = [GridItem(.adaptive(minimum: 190, maximum: 230), spacing: 12,
                                    alignment: .top)]

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(Theme.stroke)
            ScrollView {
                LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                    ForEach(projects) { project in
                        Button { open(project) } label: { ProjectCard(project: project) }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("Open") { open(project) }
                                Divider()
                                ProjectMenuItems(project: project, pending: $projectAction)
                            }
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
        .projectActions($projectAction)
        .sheet(isPresented: $showNewProject) { NewProjectSheet() }
        .onChange(of: store.projects.isEmpty) { if $0 { onBack() } }
    }

    private var header: some View {
        HStack {
            Button { onBack() } label: { Label("Home", systemImage: "chevron.left") }
                .buttonStyle(.plain).foregroundStyle(Theme.textSecondary)
            Spacer()
            Text("Projects").font(.headline).foregroundStyle(Theme.textPrimary)
            Spacer()
            Button { showNewProject = true } label: { Label("New Project", systemImage: "plus") }
                .controlSize(.small)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }

    private func open(_ project: Project) {
        store.sidebarSelection = .project(project.id)
        store.route = .browser
    }
}

private struct ProjectCard: View {
    @ObservedObject private var accessEpoch = AccessEpoch.shared
    @EnvironmentObject private var store: LibraryStore
    let project: Project
    @State private var cover: NSImage?

    private var members: [MediaItem] { store.items(inProject: project.id) }
    /// What's waiting: clips to check in a film, unreviewed flags otherwise.
    private var waiting: Int {
        project.type == .film
            ? members.filter { $0.kind == .video && $0.effectiveSlateStatus == .needsReview }.count
            : members.filter { !$0.qualityFlags.isEmpty && $0.effectiveReviewState == .unreviewed }.count
    }
    private var accent: Color { Color(hex: project.type.accentHex) ?? Theme.accent }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            coverArea
                .frame(height: 96)
                .frame(maxWidth: .infinity)
                .clipped()

            VStack(alignment: .leading, spacing: 3) {
                Text(project.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Label(project.type.displayName, systemImage: project.type.symbolName)
                        .labelStyle(.titleAndIcon)
                    Text("· \(project.itemCount) clip\(project.itemCount == 1 ? "" : "s")")
                    Spacer()
                    if waiting > 0 {
                        Text(project.type == .film ? "\(waiting) to check" : "\(waiting) flagged")
                            .foregroundStyle(Theme.warning)
                    }
                }
                .font(.caption2)
                .foregroundStyle(Theme.textTertiary)
                .lineLimit(1)
                Text("Edited \(project.updatedAt.formatted(.relative(presentation: .named)))")
                    .font(.caption2).foregroundStyle(Theme.textTertiary)
            }
            .padding(10)
        }
        .background(Theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                .strokeBorder(Theme.stroke, lineWidth: 1))
        .task(id: "\(project.id)|\(accessEpoch.value)") { await loadCover() }
    }

    @ViewBuilder
    private var coverArea: some View {
        if let cover {
            Image(nsImage: cover).resizable().scaledToFill()
        } else {
            ZStack {
                LinearGradient(colors: [accent.opacity(0.35), Theme.surfaceRaised],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: project.type.symbolName)
                    .font(.title)
                    .foregroundStyle(accent)
            }
        }
    }

    private func loadCover() async {
        guard let first = members.first else { cover = nil; return }
        cover = await ThumbnailService.shared.thumbnail(for: first)
    }
}
