//
//  DetailPanel.swift
//  The Vault
//
//  Right-side sliding inspector for the focused item: full-res photo preview
//  with zoom, inline video playback with scrubbing, a full metadata table,
//  and an inline tag + project editor.
//

import SwiftUI
import AVKit

struct DetailPanel: View {
    @EnvironmentObject private var store: LibraryStore

    private var item: MediaItem? {
        store.detailItemID.flatMap { store.item($0) }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(Theme.stroke)
            if let item {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        PreviewArea(item: item)
                            .frame(height: 240)
                            .frame(maxWidth: .infinity)
                            .background(Color.black)
                            .clipShape(RoundedRectangle(cornerRadius: Theme.cornerRadius))

                        if let pid = filmProjectID(for: item) {
                            FilmInspector(item: item, projectID: pid)
                        }
                        AnalysisSection(item: item)
                        ContentTagEditor(item: item)
                        TagEditor(item: item)
                        ProjectMembership(item: item)
                        MetadataTable(item: item)
                        actions(for: item)
                    }
                    .padding(14)
                }
            } else {
                Spacer()
                Text("No selection").foregroundStyle(Theme.textTertiary)
                Spacer()
            }
        }
        .background(Theme.surface)
    }

    /// The film project on screen, when this clip is a video in it.
    private func filmProjectID(for item: MediaItem) -> UUID? {
        guard item.kind == .video, let pid = store.currentProjectID,
              store.project(pid)?.type == .film, item.projectIDs.contains(pid) else { return nil }
        return pid
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(item?.displayName ?? "Preview")
                    .font(.headline)
                    .lineLimit(1)
                    .foregroundStyle(Theme.textPrimary)
                // The file on disk keeps its name; show it when the in-app name differs.
                if let item, item.hasDisplayName {
                    Text(item.filename).font(.caption).lineLimit(1).foregroundStyle(Theme.textTertiary)
                }
            }
            Spacer()
            Button {
                store.detailItemID = nil
            } label: { Image(systemName: "sidebar.right") }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.textSecondary)
                .help("Close panel")
                .accessibilityLabel("Close detail panel")
        }
        .padding(12)
    }

    private func actions(for item: MediaItem) -> some View {
        HStack(spacing: 8) {
            KeyButton("Reveal in Finder", shortcut: Shortcut("r", [.command, .shift]), role: .standalone,
                      registersShortcut: false) {
                NSWorkspace.shared.reveal([item.url])
            }
            KeyButton("Copy Path", shortcut: Shortcut("c", [.command, .shift]), role: .standalone,
                      registersShortcut: false) {
                NSPasteboard.general.writeFileURLs(store.fileURLs(for: [item.id]))
            }
        }
    }
}

// MARK: - Film inspector (scene/take, rating, shot size, location)

private struct FilmInspector: View {
    @EnvironmentObject private var store: LibraryStore
    let item: MediaItem
    let projectID: UUID
    @State private var editing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.editorName).font(.title3.weight(.semibold)).foregroundStyle(Theme.textPrimary)
                    Text(statusLine).font(.caption).foregroundStyle(statusColor)
                }
                Spacer()
                Button("Edit Slate…") { editing = true }
                    .controlSize(.small)
                    .help("Scene & take, insert, room tone or no slate (⌘E)")
            }
            if let slate = item.slate, item.slateOverride == nil,
               slate.visualReading != nil || slate.audioReading != nil {
                HStack(spacing: 10) {
                    if let v = slate.visualReading { Label("Slate \(v.label)", systemImage: "camera.viewfinder") }
                    if let a = slate.audioReading { Label("Heard \(a.label)", systemImage: "waveform") }
                }
                .font(.caption).foregroundStyle(Theme.textSecondary)
            }

            Picker("Rating", selection: Binding(get: { item.keeper },
                                                set: { store.setKeeper($0, for: [item.id]) })) {
                ForEach(Keeper.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .help("Circled takes are marked for your editor; NG takes are left out of hand-offs")

            HStack(spacing: 10) {
                Picker("Shot", selection: Binding(get: { item.shotSize ?? "" },
                                                  set: { store.setShotSize($0.isEmpty ? nil : $0, for: [item.id]) })) {
                    Text("None").tag("")
                    ForEach(store.shotSizes(for: projectID), id: \.self) { Text($0).tag($0) }
                    if let size = item.shotSize, !store.shotSizes(for: projectID).contains(size) { Text(size).tag(size) }
                }
                Picker("Location", selection: Binding(get: { item.filmLocation ?? "" },
                                                      set: { store.setFilmLocation($0.isEmpty ? nil : $0, for: [item.id], in: projectID) })) {
                    Text("None").tag("")
                    ForEach(store.locations(for: projectID), id: \.self) { Text($0).tag($0) }
                }
                .disabled(store.locations(for: projectID).isEmpty)
                .help(store.locations(for: projectID).isEmpty ? "Add locations from the Log step's Locations button" : "Where this was shot")
            }
            .controlSize(.small)
        }
        .padding(12)
        .cardBackground(Theme.surfaceRaised)
        .sheet(isPresented: $editing) {
            SlateEditSheet(item: item, projectID: projectID,
                           initialKind: item.isRoomTone ? .roomTone : item.isInsert ? .insert : item.isNoSlate ? .noSlate : .sceneTake) {
                store.setSlateOverride($0, for: [item.id])
            }
            .environmentObject(store)
        }
    }

    private var statusLine: String {
        if item.slateOverride != nil { return "Set by you" }
        switch item.effectiveSlateStatus {
        case .detected?: return "Read from the footage"
        case .needsReview?: return item.slate?.reviewNote ?? "Needs your eye"
        case .noSlate?: return "No slate found"
        case .roomTone?: return "Room tone"
        case .insert?: return "Insert"
        case nil: return "Not read yet"
        default: return ""
        }
    }

    private var statusColor: Color {
        item.slateOverride == nil && item.effectiveSlateStatus == .needsReview ? Theme.warning : Theme.textTertiary
    }
}

// MARK: - Preview

private struct PreviewArea: View {
    let item: MediaItem

    var body: some View {
        switch item.kind {
        case .photo: PhotoPreview(item: item)
        // Open the clip's source first: AVPlayer reads lazily for as long as
        // it plays, and the source's scope stays open while it's in the library.
        case .video: VideoPreview(url: SourceAccess.shared.withAccess(to: item) { item.url })
        }
    }
}

/// Full-res photo with pinch / scroll zoom.
private struct PhotoPreview: View {
    let item: MediaItem
    @State private var image: NSImage?
    @State private var zoom: CGFloat = 1

    var body: some View {
        ZStack {
            if let image {
                ScrollView([.horizontal, .vertical]) {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                        .scaleEffect(zoom)
                        .gesture(MagnificationGesture()
                            .onChanged { zoom = max(1, min(5, $0)) })
                        .frame(minWidth: 0, minHeight: 0)
                }
                .overlay(alignment: .bottomTrailing) {
                    if zoom > 1 {
                        Button("Reset Zoom") { withAnimation { zoom = 1 } }
                            .controlSize(.mini)
                            .padding(6)
                    }
                }
            } else {
                ProgressView()
            }
        }
        .task(id: item.id) {
            image = await ThumbnailService.shared.thumbnail(for: item)
            // For full-res, load the original directly if readable.
            if item.isReadable, let full = NSImage(contentsOf: item.url) { image = full }
        }
    }
}

/// Inline AVKit player with native scrubbing controls.
///
/// Wraps AppKit's `AVPlayerView` directly rather than SwiftUI's `VideoPlayer`.
/// The SwiftUI wrapper crashes on some macOS builds while instantiating its
/// generic metadata inside `_AVKit_SwiftUI` (abort in `getSuperclassMetadata`);
/// `AVPlayerView` avoids that code path entirely.
private struct VideoPreview: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.videoGravity = .resizeAspect
        view.player = AVPlayer(url: url)
        context.coordinator.currentURL = url
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        // Switch the player only when the selected clip actually changes.
        if context.coordinator.currentURL != url {
            view.player?.pause()
            view.player = AVPlayer(url: url)
            context.coordinator.currentURL = url
        }
    }

    static func dismantleNSView(_ view: AVPlayerView, coordinator: Coordinator) {
        view.player?.pause()
        view.player = nil
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var currentURL: URL?
    }
}
