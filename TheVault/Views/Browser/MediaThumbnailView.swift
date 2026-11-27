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
    @ObservedObject private var accessEpoch = AccessEpoch.shared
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
        .aspectRatio(16.0 / 9.0, contentMode: .fill)
        .clipShape(RoundedRectangle(cornerRadius: Theme.thumbnailCorner, style: .continuous))
        .contentShape(Rectangle())
        // One VoiceOver element per clip: its name, kind, length and flags.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .task(id: "\(item.id)|\(accessEpoch.value)") { await load() }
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

    // MARK: Overlays — what it is (bottom left), how long (bottom right),
    // and only the marks that need noticing (top).

    private var overlays: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 4) {
                if !item.qualityFlags.isEmpty { flagBadge }
                Spacer()
                if item.isNG {
                    Text("NG").font(.system(size: 11, weight: .bold))
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Theme.dangerFill, in: Capsule())
                        .help("No good: left out of hand-offs")
                }
                if item.isCircled == true {
                    Image(systemName: "star.fill").font(.system(size: 10))
                        .padding(4).background(.black.opacity(0.5), in: Circle())
                        .foregroundStyle(Theme.accent)
                        .help("Circled take")
                }
            }
            Spacer()
            HStack(alignment: .lastTextBaseline) {
                label
                Spacer(minLength: 6)
                if let duration = item.formattedDuration {
                    Text(duration).font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.85))
                }
            }
            .padding(.horizontal, 2)
        }
        .padding(6)
        .foregroundStyle(.white)
        .background(alignment: .bottom) {
            LinearGradient(colors: [.black.opacity(0.7), .clear], startPoint: .bottom, endPoint: .top)
                .frame(height: 40)
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private var label: some View {
        if let st = item.effectiveSceneTake, item.effectiveSlateStatus == .detected {
            code(st.label + (item.shotSize.map { " · \($0)" } ?? ""))
                .help(item.slateOverride != nil ? "Named by you" : "Read from the slate / callout")
        } else if let ins = item.insert {
            code("\(ins.scene) INS" + (item.shotSize.map { " · \($0)" } ?? ""))
        } else if item.isRoomTone {
            caption(item.roomTone.map { "Room tone · \($0.location)" } ?? "Room tone")
        } else if item.isNoSlate {
            caption(item.shotDescription ?? "No slate")
        } else if let date = item.captureDate {
            caption(date.timeOnly)
        }
    }

    /// Scene/take codes are measurements, so monospaced.
    private func code(_ text: String) -> some View {
        Text(text).font(.system(size: 11, weight: .bold, design: .monospaced)).lineLimit(1)
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.system(size: 11, weight: .medium)).lineLimit(1)
    }

    /// Quality flags: red for a likely mistake, amber for a technical issue.
    private var flagBadge: some View {
        let flags = item.qualityFlags
        let isMistake = flags.contains { $0.isMistake }
        return HStack(spacing: 2) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 9))
            Text("\(flags.count)").font(.system(size: 11, weight: .bold))
        }
        .padding(.horizontal, 5).padding(.vertical, 1)
        .background((isMistake ? Theme.dangerFill : Theme.warning), in: Capsule())
        .foregroundStyle(isMistake ? .white : .black)
        .help(flags.map(\.displayName).sorted().joined(separator: ", "))
    }

    private var selectionRing: some View {
        RoundedRectangle(cornerRadius: Theme.thumbnailCorner, style: .continuous)
            .strokeBorder(isSelected ? Theme.accent : .clear, lineWidth: 2)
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
