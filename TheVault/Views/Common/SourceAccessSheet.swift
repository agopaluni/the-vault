//
//  SourceAccessSheet.swift
//  The Vault
//
//  Shown when sources are in the library but macOS won't let the app read
//  them yet — typically the first launch after The Vault started running in
//  the App Sandbox, when folders added before then have to be picked once
//  more. Nothing is removed: clips, tags and slates stay, and saved frames
//  keep showing until the folder is located.
//

import SwiftUI

struct SourceAccessSheet: View {
    @EnvironmentObject private var store: LibraryStore
    let onDone: () -> Void

    var body: some View {
        let pending = store.sourcesNeedingAccess
        VStack(alignment: .leading, spacing: 14) {
            Text("Allow access to your footage")
                .font(.system(size: 17, weight: .semibold))
            Text("The Vault now runs in the macOS App Sandbox, so it can only read folders you’ve picked. "
                 + "Pick each folder once more and it will stay available. Your clips, tags and slates are kept.")
                .font(.system(size: 13))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 0) {
                ForEach(pending) { source in
                    HStack(spacing: 10) {
                        Image(systemName: source.mediaType.symbolName)
                            .foregroundStyle(Theme.textTertiary)
                            .frame(width: 18)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(source.label.isEmpty ? source.url.lastPathComponent : source.label)
                                .lineLimit(1)
                            Text(source.path)
                                .font(.caption).foregroundStyle(Theme.textTertiary)
                                .lineLimit(1).truncationMode(.middle)
                        }
                        Spacer(minLength: 8)
                        Text("\(source.indexedItemCount) clips")
                            .font(.caption).foregroundStyle(Theme.textTertiary)
                        Button("Locate…") { SourcePicker.relocate(source, into: store) }
                    }
                    .padding(.vertical, 8)
                    .accessibilityElement(children: .combine)
                    if source.id != pending.last?.id { Divider() }
                }
            }
            .padding(.horizontal, 12)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.surface))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.stroke))

            HStack {
                Text("Drives that aren’t plugged in will be asked about when you connect them.")
                    .font(.caption).foregroundStyle(Theme.textTertiary)
                Spacer()
                Button("Later") { onDone() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 520)
        .onChange(of: pending.isEmpty) { if $0 { onDone() } }
    }
}
