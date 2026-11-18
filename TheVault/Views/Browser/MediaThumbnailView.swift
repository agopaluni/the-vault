//
//  MediaThumbnailView.swift
//  The Vault
//
//  A single grid cell: async-loaded thumbnail with a shimmer placeholder, plus
//  overlay badges (date/time, location pill, duration, camera/type icon).
//  Selection ring + drag-out are handled here.
//

import SwiftUI

struct MediaThumbnailView: View {
    let item: MediaItem
    let isSelected: Bool

    @State private var image: NSImage?
    @State private var didFail = false

    var body: some View {
        ZStack {
            thumbnail
            overlays
            selectionRing
        }
        .aspectRatio(1, contentMode: .fill)
        .clipShape(RoundedRectangle(cornerRadius: Theme.thumbnailCorner, style: .continuous))
        .contentShape(Rectangle())
        // One VoiceOver element per clip: its name, kind, length and flags.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .task(id: item.id) { await load() }
    }

    private var accessibilityText: String {
        var parts = [item.displayName, item.kind.displayName]
        if let d = item.formattedDuration { parts.append(d) }
        if item.isCircled == true { parts.append("circled") }
        if !item.qualityFlags.isEmpty {
            parts.append(item.qualityFlags.map(\.displayName).sorted().joined(separator: ", "))
        }
        if let place = item.locationName { parts.append(place) }
        return parts.joined(separator: ", ")
    }

    // MARK: Image

    @ViewBuilder
    private var thumbnail: some View {
        GeometryReader { geo in
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
            } else if didFail {
                ZStack {
                    Theme.surfaceRaised
                    Image(systemName: item.kind == .video ? "video.slash" : "photo")
                        .font(.title2)
                        .foregroundStyle(Theme.textTertiary)
                }
            } else {
                ShimmerView()
            }
        }
    }

    private func load() async {
        image = nil
        didFail = false
        if let img = await ThumbnailService.shared.thumbnail(for: item) {
            image = img
        } else {
            didFail = true
        }
    }

    // MARK: Overlays

    private var overlays: some View {
        VStack {
            HStack(alignment: .top) {
                // Type / camera icon
                Image(systemName: item.kind == .video ? "video.fill" : "camera.fill")
                    .font(.caption2)
                    .padding(4)
                    .background(.black.opacity(0.45), in: Capsule())
                if !item.qualityFlags.isEmpty { flagBadge }
                Spacer()
                if let duration = item.formattedDuration {
                    badge(duration, systemImage: "play.fill")
                }
            }
            Spacer()
            HStack(alignment: .bottom) {
                if item.isNG {
                    Text("NG").font(.system(size: 9, weight: .bold))
                        .padding(.horizontal, 4).padding(.vertical, 2)
                        .background(Theme.dangerFill, in: Capsule())
                        .help("No good — left out of hand-offs")
                }
                if item.isCircled == true {
                    Image(systemName: "star.fill").font(.system(size: 10))
                        .padding(3).background(.black.opacity(0.5), in: Circle())
                        .foregroundStyle(Theme.accent)
                        .help("Circled take")
                }
                if let st = item.effectiveSceneTake, item.effectiveSlateStatus == .detected {
                    sceneTakeBadge(st.label + (item.shotSize.map { " · \($0)" } ?? ""))
                } else if let ins = item.insert {
                    sceneTakeBadge("\(ins.scene) INS" + (item.shotSize.map { " · \($0)" } ?? ""))
                } else if item.isRoomTone {
                    badge(item.roomTone.map { "Room Tone · \($0.location)" } ?? "Room Tone", systemImage: "waveform")
                } else if item.isNoSlate {
                    badge("No Slate")
                } else if let date = item.captureDate {
                    badge(date.timeOnly)
                }
                Spacer()
                if let location = item.locationName {
                    locationPill(location)
                }
            }
        }
        .padding(6)
        .foregroundStyle(.white)
    }

    /// Warning badge summarizing quality flags. Red when the clip is likely a
    /// mistake, amber for technical-quality issues only.
    private var flagBadge: some View {
        let flags = item.qualityFlags
        let isMistake = flags.contains { $0.isMistake }
        return HStack(spacing: 2) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10))
            Text("\(flags.count)").font(.system(size: 11, weight: .bold))
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
        .background((isMistake ? Theme.dangerFill : Theme.warning), in: Capsule())
        .foregroundStyle(isMistake ? .white : .black)
        .help(flags.map(\.displayName).sorted().joined(separator: ", "))
    }

    private func badge(_ text: String, systemImage: String? = nil) -> some View {
        HStack(spacing: 3) {
            if let systemImage { Image(systemName: systemImage).font(.system(size: 9)) }
            Text(text).font(.system(size: 11, weight: .medium))
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 2)
        .background(.black.opacity(0.5), in: Capsule())
    }

    /// Scene/take ("1B T1") for slated film clips.
    private func sceneTakeBadge(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .bold, design: .monospaced))
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(.white.opacity(0.9), in: RoundedRectangle(cornerRadius: 3))
            .foregroundStyle(.black)
            .help(item.slateOverride != nil ? "Set by hand" : "Read from the slate / callout")
    }

    private func locationPill(_ text: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: "mappin").font(.system(size: 9))
            Text(text).font(.system(size: 11, weight: .medium)).lineLimit(1)
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 2)
        .frame(maxWidth: 130, alignment: .leading)
        .background(.black.opacity(0.55), in: Capsule())
        .foregroundStyle(.white)
    }

    private var selectionRing: some View {
        RoundedRectangle(cornerRadius: Theme.thumbnailCorner, style: .continuous)
            .strokeBorder(isSelected ? Theme.accent : .clear, lineWidth: 3)
    }
}

/// A subtle animated shimmer placeholder used while thumbnails load. With
/// Reduce Motion on, the sweep is replaced by a still, slightly lifted tile:
/// the "loading" state stays legible without a looping animation.
struct ShimmerView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase: CGFloat = -1

    var body: some View {
        if reduceMotion {
            Theme.surfaceRaised.overlay(Color.white.opacity(0.03))
                .accessibilityLabel("Loading thumbnail")
        } else {
            Theme.surfaceRaised
                .overlay(
                    GeometryReader { geo in
                        LinearGradient(
                            colors: [.clear, .white.opacity(0.06), .clear],
                            startPoint: .leading, endPoint: .trailing)
                        .frame(width: geo.size.width * 1.5)
                        .offset(x: phase * geo.size.width * 1.5)
                    }
                )
                .onAppear {
                    withAnimation(.linear(duration: 1.1).repeatForever(autoreverses: false)) {
                        phase = 1.2
                    }
                }
                .clipped()
                .accessibilityLabel("Loading thumbnail")
        }
    }
}
