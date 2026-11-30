//
//  SidebarView.swift
//  The Vault
//
//  Left navigation: the Library, your projects, and (collapsed) tags. Sources
//  live where they're used — in a project's Footage step, or the Library's
//  Sources menu. Folders dropped here are added to whatever is open.
//

import SwiftUI
import UniformTypeIdentifiers

struct SidebarView: View {
    @EnvironmentObject private var store: LibraryStore
    @State private var showNewProject = false
    @State private var projectAction: ProjectAction?
    @AppStorage("sidebar.tagsExpanded") private var tagsExpanded = false

    var body: some View {
        List(selection: Binding(
            get: { store.sidebarSelection },
            set: { store.sidebarSelection = $0 ?? .allMedia })) {

            Label("Library", systemImage: "photo.stack")
                .tag(SidebarSelection.allMedia)
            projectsSection
            if !store.tags.isEmpty { tagsSection }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .background(Theme.surface)
        .safeAreaInset(edge: .top, spacing: 0) { topBar }
        .safeAreaInset(edge: .bottom, spacing: 0) { driveStatus }
        .ignoresSafeArea(.container, edges: .top)
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            handleFolderDrop(providers); return true
        }
        .sheet(isPresented: $showNewProject) { NewProjectSheet() }
        .projectActions($projectAction)
    }

    /// Room for the traffic lights and the system's sidebar toggle.
    private var topBar: some View {
        Color.clear.frame(height: Theme.headerHeight)
    }

    // MARK: Sections

    private var projectsSection: some View {
        Section {
            ForEach(store.projects) { project in
                Label {
                    HStack {
                        Text(project.name).lineLimit(1)
                        Spacer()
                        Text("\(project.itemCount)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(Theme.textTertiary)
                    }
                } icon: {
                    Image(systemName: project.type.symbolName)
                        .foregroundStyle(Theme.textTertiary)
                }
                .tag(SidebarSelection.project(project.id))
                .contextMenu { ProjectMenuItems(project: project, pending: $projectAction) }
            }
        } header: {
            HStack {
                Text("Projects")
                Spacer()
                Button { showNewProject = true } label: { Image(systemName: "plus") }
                    .buttonStyle(IconButtonStyle(size: 20))
                    .help("New Project")
                    .accessibilityLabel("New Project")
            }
        }
    }

    private var tagsSection: some View {
        Section {
            DisclosureGroup("Tags", isExpanded: $tagsExpanded) {
                ForEach(store.tags) { tag in
                    Label {
                        Text(tag.name)
                    } icon: {
                        Circle().fill(tag.color).frame(width: 8, height: 8)
                    }
                    .tag(SidebarSelection.tag(tag.id))
                    .contextMenu {
                        Button("Delete Tag", role: .destructive) { store.deleteTag(tag.id) }
                    }
                }
            }
            .foregroundStyle(Theme.textSecondary)
        }
    }

    /// One quiet line per disconnected drive, so a missing card is never a surprise.
    @ViewBuilder
    private var driveStatus: some View {
        let offline = offlineSources
        if !offline.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(offline) { source in
                    if source.needsAccess {
                        Button { SourcePicker.relocate(source, into: store) } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 7) {
                                Circle().fill(Theme.warning).frame(width: 7, height: 7).accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(source.label).lineLimit(1).truncationMode(.middle)
                                    Text("Needs access — Locate…").font(.caption2)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .help("Pick this folder again so macOS lets The Vault read it")
                    } else {
                        Button { SourcePicker.relocate(source, into: store) } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 7) {
                                Circle().fill(Theme.offline).frame(width: 7, height: 7).accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(source.label).lineLimit(1).truncationMode(.middle)
                                    Text("Disconnected — Locate…").font(.caption2)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .help("Plug the drive back in, or click to choose a copy of this folder")
                    }
                }
            }
            .font(.caption)
            .foregroundStyle(Theme.textTertiary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18).padding(.vertical, 12)
            .overlay(alignment: .top) { Rectangle().fill(Theme.stroke).frame(height: 1) }
        }
    }

    /// The sources behind what's on screen: this project's, or the library's.
    private var offlineSources: [Source] {
        let scope = store.currentProjectID.map { store.sources(ownedBy: $0) } ?? store.globalSources
        return scope.filter { !$0.isAvailable }
    }

    private func handleFolderDrop(_ providers: [NSItemProvider]) {
        for provider in providers {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                var isDir: ObjCBool = false
                guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir),
                      isDir.boolValue else { return }
                DispatchQueue.main.async { store.addSourcesInContext([url]) }
            }
        }
    }
}
