// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

#if os(macOS)
import SwiftUI

/// Shared geometry of the Songs table, so the header's labels sit over the rows' cells.
enum SongTableLayout {
    /// The row's thumbnail.
    static let leadingWidth: CGFloat = 44
    /// The row's trailing download badge and duration.
    static let trailingWidth: CGFloat = 64
    static let columnSpacing: CGFloat = 10
}

/// What a row needs to draw the table's optional columns.
struct SongRowColumns {
    let visible: [SongColumn]
    let values: SongColumnValues
    let onRate: (Int) -> Void
}

/// A row's optional-column cells, in header order.
struct SongColumnCells: View {
    let columns: SongRowColumns
    let isHovered: Bool

    var body: some View {
        HStack(spacing: SongTableLayout.columnSpacing) {
            ForEach(columns.visible) { column in
                cell(column)
                    .frame(width: column.width, alignment: column.isNumeric ? .trailing : .leading)
            }
        }
    }

    @ViewBuilder
    private func cell(_ column: SongColumn) -> some View {
        let v = columns.values
        switch column {
        case .rating:
            RatingStars(rating: v.rating, showsEmpty: isHovered, onRate: columns.onRate)
        case .album: text(v.album)
        case .genre: text(v.genre)
        case .year: text(v.year.map(String.init) ?? "")
        case .plays: text(v.plays > 0 ? String(v.plays) : "")
        case .lastPlayed: text(v.lastPlayed.map(SongTableDates.text) ?? "")
        case .added: text(v.added.map(SongTableDates.text) ?? "")
        case .bpm: text(v.bpm.map(String.init) ?? "")
        case .mood: text(v.mood)
        case .energy: text(v.energy.label)
        case .valence: text(v.valence.label)
        case .format: text(v.format)
        }
    }

    private func text(_ string: String) -> some View {
        Text(verbatim: string)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .monospacedDigit()
            .lineLimit(1)
            .truncationMode(.tail)
    }
}

/// Dates in the table: short and numeric, formatted only for the rows on screen.
@MainActor
enum SongTableDates {
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .short
        f.timeStyle = .none
        return f
    }()

    static func text(_ date: Date) -> String { formatter.string(from: date) }
}

/// Five small stars. Filled up to the rating; the empty ones show only while the row is hovered,
/// so an unrated library doesn't fill the screen with outlines. Clicking the current rating clears it.
struct RatingStars: View {
    let rating: Int
    let showsEmpty: Bool
    let onRate: (Int) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(1...5, id: \.self) { n in
                Image(systemName: n <= rating ? "star.fill" : "star")
                    .font(.system(size: 9))
                    .foregroundStyle(n <= rating ? Color.secondary : Color.secondary.opacity(showsEmpty ? 0.45 : 0))
                    .frame(width: 13, height: 18)
                    .contentShape(Rectangle())
                    .onTapGesture { onRate(n == rating ? 0 : n) }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(rating == 0 ? Text("Not rated") : Text("\(rating) of 5 stars"))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onRate(min(5, rating + 1))
            case .decrement: onRate(max(0, rating - 1))
            @unknown default: break
            }
        }
        .songTableClickTarget()
    }
}

/// The table's header: Title and Artist, the visible optional columns, Time. A click sorts by a
/// column (again to reverse it); right-click picks the columns.
struct SongTableHeader: View {
    @Binding var visible: [SongColumn]
    @Binding var sort: SongTableSort

    var body: some View {
        HStack(spacing: CassetteSpacing.s) {
            Color.clear.frame(width: SongTableLayout.leadingWidth, height: 1)
            HStack(spacing: 6) {
                label(String(localized: "Title"), key: .title)
                Text(verbatim: "·").foregroundStyle(.tertiary)
                label(String(localized: "Artist"), key: .artist)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: SongTableLayout.columnSpacing) {
                ForEach(visible) { column in
                    label(column.label, key: column.sortKey)
                        .frame(width: column.width, alignment: column.isNumeric ? .trailing : .leading)
                }
            }
            Text("Time")
                .frame(width: SongTableLayout.trailingWidth, alignment: .trailing)
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(.secondary)
        .padding(.trailing, CassetteSpacing.s)
        .padding(.vertical, 5)
        // Pinned over the rows while scrolling: opaque, and wider than the header cell so no
        // row shows through at its edges.
        .background {
            Rectangle().fill(.background)
                .padding(.horizontal, -24)
                .padding(.vertical, -2)
        }
        .contentShape(Rectangle())
        .contextMenu { columnMenu }
    }

    private func label(_ title: String, key: SongSortKey) -> some View {
        Button {
            sort = sort.toggled(to: key)
        } label: {
            HStack(spacing: 3) {
                Text(verbatim: title).lineLimit(1)
                if sort.key == key {
                    Image(systemName: sort.ascending ? "chevron.up" : "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                }
            }
            .foregroundStyle(sort.key == key ? Color.primary : Color.secondary)
        }
        .buttonStyle(.plain)
        .help(Text("Sort by \(title)"))
    }

    @ViewBuilder
    private var columnMenu: some View {
        ForEach(SongColumn.allCases) { column in
            Toggle(column.label, isOn: Binding(
                get: { visible.contains(column) },
                set: { on in
                    var set = Set(visible)
                    if on { set.insert(column) } else { set.remove(column) }
                    visible = SongColumn.allCases.filter(set.contains)
                }
            ))
        }
        Divider()
        Button("Reset Columns") { visible = SongColumn.defaultVisible }
    }
}
#endif
