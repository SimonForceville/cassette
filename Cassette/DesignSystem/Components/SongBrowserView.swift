// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

#if os(macOS)
import SwiftUI

/// Genre → Artist → Album columns above the Songs table. Each pick narrows the next column and
/// the table; "All" at the top of a column clears that pick.
struct SongBrowserView: View {
    let columns: SongBrowserColumns
    let selection: SongBrowserSelection
    let onSelect: (SongBrowserSelection) -> Void

    var body: some View {
        HStack(spacing: 0) {
            BrowserColumn(
                title: String(localized: "Genres"),
                entries: columns.genres,
                allCount: columns.totalSongs,
                picked: selection.genre,
                onPick: { onSelect(selection.picking(genre: $0)) }
            )
            Divider()
            BrowserColumn(
                title: String(localized: "Artists"),
                entries: columns.artists,
                allCount: nil,
                picked: selection.artist,
                onPick: { onSelect(selection.picking(artist: $0)) }
            )
            Divider()
            BrowserColumn(
                title: String(localized: "Albums"),
                entries: columns.albums,
                allCount: nil,
                picked: selection.album,
                onPick: { onSelect(selection.picking(album: $0)) }
            )
        }
    }
}

private struct BrowserColumn: View {
    let title: String
    let entries: [SongBrowserEntry]
    /// Songs behind "All"; nil to add up the column's own counts.
    let allCount: Int?
    let picked: String?
    let onPick: (String?) -> Void

    /// "All" needs a tag too; ids are never empty.
    private static let allTag = ""

    var body: some View {
        List(selection: Binding<String?>(
            get: { picked ?? Self.allTag },
            set: { onPick(($0 == nil || $0 == Self.allTag) ? nil : $0) }
        )) {
            Section {
                row(name: String(localized: "All"), count: allCount ?? entries.reduce(0) { $0 + $1.count })
                    .tag(Self.allTag)
                ForEach(entries) { entry in
                    row(name: entry.name.isEmpty ? String(localized: "Unknown") : entry.name, count: entry.count)
                        .tag(entry.id)
                }
            } header: {
                Text(verbatim: title)
            }
        }
        .listStyle(.plain)
        .frame(minWidth: 140, maxWidth: .infinity)
    }

    private func row(name: String, count: Int?) -> some View {
        HStack {
            Text(verbatim: name).lineLimit(1)
            Spacer(minLength: 4)
            if let count {
                Text(verbatim: count.formatted())
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .font(.system(size: 12))
    }
}
#endif
