// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

#if os(macOS)
import SwiftUI
import AppKit

// MARK: - Why an NSTableView
//
// The Songs screen holds the whole library. A SwiftUI `List` there kept a view value, its
// closures, an environment box and `ForEachState` alive for EVERY row, on screen or not: a heap
// dump showed ~150–200 MB of that for 10,600 songs, against ~35 MB for the songs themselves.
// This table makes cells only for the rows on screen and reuses them while scrolling. Each cell
// still draws the SwiftUI `SongRow`, so rows look and behave as they did.
//
// The table owns the mouse: click and ⇧/⌘-click select, double-click and Return play, and the
// selected rows drag onto a playlist. Parts of a row that take their own clicks (the artist link,
// the rating stars) mark themselves with `songTableClickTarget()`; a click there goes to the row.

/// Where in its row a part that takes its own clicks sits. One per cell.
@MainActor
final class SongTableClickTargets {
    private var rects: [UUID: CGRect] = [:]

    func set(_ rect: CGRect?, for id: UUID) { rects[id] = rect }
    func contains(_ point: CGPoint) -> Bool { rects.values.contains { $0.contains(point) } }
}

extension EnvironmentValues {
    /// Set inside a Songs table cell; nil everywhere else.
    @Entry var songTableClickTargets: SongTableClickTargets? = nil
}

extension View {
    /// Marks a part of a song row that handles its own clicks. In the Songs table, a click on it
    /// goes to the row instead of selecting it; anywhere else this does nothing.
    func songTableClickTarget() -> some View {
        modifier(SongTableClickTarget())
    }
}

private struct SongTableClickTarget: ViewModifier {
    @Environment(\.songTableClickTargets) private var targets
    @State private var id = UUID()

    func body(content: Content) -> some View {
        if let targets {
            content
                .onGeometryChange(for: CGRect.self) { proxy in
                    proxy.frame(in: .named(SongTableCell.coordinateSpace))
                } action: { frame in
                    targets.set(frame, for: id)
                }
                .onDisappear { targets.set(nil, for: id) }
        } else {
            content
        }
    }
}

/// Scrolls the table from SwiftUI (the A–Z bar, a new sort).
@MainActor
final class SongTableController {
    fileprivate weak var tableView: NSTableView?

    /// Puts `row` at the top, or as near as the end of the list allows.
    func scroll(toRow row: Int) {
        guard let tableView, let scrollView = tableView.enclosingScrollView,
              row >= 0, row < tableView.numberOfRows else { return }
        let clip = scrollView.contentView
        let maxY = max(0, tableView.bounds.height - clip.bounds.height)
        clip.scroll(to: NSPoint(x: 0, y: min(tableView.rect(ofRow: row).minY, maxY)))
        scrollView.reflectScrolledClipView(clip)
    }
}

enum SongTableMetrics {
    /// The row's 44pt cover plus `SongRow`'s vertical padding.
    static let rowHeight: CGFloat = 44 + 2 * CassetteSpacing.s
    /// Space before the cover; the header uses it too, so its labels sit over the cells.
    static let leadingInset: CGFloat = CassetteSpacing.s

    /// Width a classic (always visible) scroller takes from the rows; 0 with overlay scrollers.
    /// The header, which sits outside the table, leaves the same room so its labels line up.
    static var scrollerInset: CGFloat {
        NSScroller.preferredScrollerStyle == .legacy
            ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy)
            : 0
    }
}

// MARK: - Table

struct SongTableView: NSViewRepresentable {
    let songs: [DisplayableSong]
    /// Bumped by the view model whenever `songs` is replaced, not just extended.
    let revision: Int
    /// Aligned with `songs`; may briefly lag it, so rows past its end show blank cells.
    let columnValues: [SongColumnValues]
    let visibleColumns: [SongColumn]
    /// Album id → the album's cover id; rows of an album show its cover rather than their own.
    let albumCoverIds: [String: String]
    let downloadedIds: Set<String>
    let downloadingIds: Set<String>
    let favoriteIds: Set<String>
    @Binding var selection: Set<Int>
    let controller: SongTableController
    /// Double-click or Return on one row: plays the whole list from there.
    let onPlay: (Int) -> Void
    /// Double-click or Return on a selection of several rows: plays just those.
    let onPlaySongs: ([DisplayableSong]) -> Void
    let onRate: (Int, Int) -> Void
    let onDownload: (String) -> Void
    let onRemoveDownload: (String) -> Void
    let onAddToPlaylist: ([DisplayableSong]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeNSView(context: Context) -> NSScrollView {
        let tableView = SongNSTableView()
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("song"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.style = .plain
        tableView.rowHeight = SongTableMetrics.rowHeight
        tableView.intercellSpacing = .zero
        tableView.backgroundColor = .clear
        tableView.gridStyleMask = []
        tableView.focusRingType = .none
        tableView.allowsMultipleSelection = true
        tableView.allowsEmptySelection = true
        tableView.allowsTypeSelect = false
        tableView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        tableView.setDraggingSourceOperationMask(.copy, forLocal: true)
        tableView.setDraggingSourceOperationMask(.copy, forLocal: false)
        tableView.dataSource = context.coordinator
        tableView.delegate = context.coordinator
        tableView.target = context.coordinator
        tableView.doubleAction = #selector(Coordinator.doubleClicked(_:))
        tableView.onReturn = { [weak coordinator = context.coordinator] in coordinator?.playSelection() }

        let scrollView = NSScrollView()
        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        // SwiftUI already lays this view out below the toolbar.
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsetsZero

        context.coordinator.tableView = tableView
        context.coordinator.environment = context.environment
        context.coordinator.shownRevision = revision
        context.coordinator.shownCount = songs.count
        controller.tableView = tableView
        tableView.sizeLastColumnToFit()
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        coordinator.environment = context.environment
        controller.tableView = coordinator.tableView
        guard let tableView = coordinator.tableView else { return }

        if coordinator.shownRevision != revision || coordinator.shownCount != songs.count {
            coordinator.shownRevision = revision
            coordinator.shownCount = songs.count
            tableView.reloadData()
        } else {
            // Same rows: refresh only the cells on screen (downloads, favourites, columns, the
            // selection a context menu acts on). Off-screen rows are configured when they appear.
            coordinator.reconfigureVisibleRows()
        }

        let shown = Set(tableView.selectedRowIndexes)
        if shown != selection {
            coordinator.isSyncingSelection = true
            tableView.selectRowIndexes(IndexSet(selection), byExtendingSelection: false)
            coordinator.isSyncingSelection = false
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        var parent: SongTableView
        var environment = EnvironmentValues()
        weak var tableView: SongNSTableView?
        var shownRevision = 0
        var shownCount = 0
        var isSyncingSelection = false

        init(parent: SongTableView) {
            self.parent = parent
        }

        // MARK: Data

        func numberOfRows(in tableView: NSTableView) -> Int { parent.songs.count }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            let content = rowContent(row)
            if let cell = tableView.makeView(withIdentifier: SongTableCell.identifier, owner: nil) as? SongTableCell {
                cell.configure(content)
                return cell
            }
            return SongTableCell(content: content)
        }

        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            if let rowView = tableView.makeView(withIdentifier: SongTableRowView.identifier, owner: nil) as? SongTableRowView {
                return rowView
            }
            let rowView = SongTableRowView()
            rowView.identifier = SongTableRowView.identifier
            return rowView
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !isSyncingSelection, let tableView else { return }
            let selected = Set(tableView.selectedRowIndexes)
            if selected != parent.selection { parent.selection = selected }
        }

        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? {
            guard parent.songs.indices.contains(row) else { return nil }
            // One string per row, like the SwiftUI lists: AppKit badges the drag with the count.
            return SongDrag.pasteboardString(for: parent.songs[row]) as NSString
        }

        // MARK: Rows

        func reconfigureVisibleRows() {
            guard let tableView else { return }
            let visible = tableView.rows(in: tableView.visibleRect)
            guard visible.length > 0 else { return }
            for row in visible.location..<(visible.location + visible.length) {
                (tableView.view(atColumn: 0, row: row, makeIfNecessary: false) as? SongTableCell)?
                    .configure(rowContent(row))
            }
        }

        private func rowContent(_ row: Int) -> SongTableRowContent {
            let parent = parent
            let song = parent.songs[row]
            let downloaded = parent.downloadedIds.contains(song.id)
            let downloading = parent.downloadingIds.contains(song.id)
            // A right-click on a selected row acts on the whole selection; on any other row, on
            // that row alone.
            let menuRows = parent.selection.contains(row) ? parent.selection : [row]
            return SongTableRowContent(
                song: song.withDownloaded(downloaded),
                index: row,
                isFavorite: parent.favoriteIds.contains("song:\(song.id)"),
                isDownloading: downloading,
                coverArtOverride: song.albumId.flatMap { parent.albumCoverIds[$0] },
                columns: SongRowColumns(
                    visible: parent.visibleColumns,
                    values: parent.columnValues.indices.contains(row) ? parent.columnValues[row] : .empty,
                    onRate: { parent.onRate(row, $0) }
                ),
                onDownload: (downloaded || downloading) ? nil : { parent.onDownload(song.id) },
                onRemoveDownload: downloaded ? { parent.onRemoveDownload(song.id) } : nil,
                menu: SongSelectionMenu(
                    songs: parent.songs,
                    indices: menuRows,
                    onDownload: parent.onDownload,
                    onRemoveDownload: parent.onRemoveDownload,
                    onAddToPlaylist: parent.onAddToPlaylist
                ),
                environment: environment
            )
        }

        // MARK: Play

        @objc func doubleClicked(_ sender: Any?) {
            guard let tableView, tableView.clickedRow >= 0 else { return }
            let row = tableView.clickedRow
            play(tableView.selectedRowIndexes.contains(row) ? tableView.selectedRowIndexes : IndexSet(integer: row))
        }

        func playSelection() {
            guard let tableView else { return }
            play(tableView.selectedRowIndexes)
        }

        private func play(_ rows: IndexSet) {
            if rows.count == 1, let row = rows.first {
                parent.onPlay(row)
            } else if rows.count > 1 {
                let songs = parent.songs
                parent.onPlaySongs(rows.compactMap { songs.indices.contains($0) ? songs[$0] : nil })
            }
        }
    }
}

// MARK: - Cell

/// What one cell draws: the row, its context menu, and the environment of the screen it sits in
/// (a cell is a separate SwiftUI hierarchy, so it does not inherit it).
struct SongTableRowContent: View {
    let song: DisplayableSong
    let index: Int
    let isFavorite: Bool
    let isDownloading: Bool
    let coverArtOverride: String?
    let columns: SongRowColumns
    let onDownload: (() -> Void)?
    let onRemoveDownload: (() -> Void)?
    let menu: SongSelectionMenu
    let environment: EnvironmentValues
    var clickTargets: SongTableClickTargets?

    var body: some View {
        SongRow(
            song: song,
            index: index + 1,
            isFavorite: isFavorite,
            columns: columns,
            coverArtOverride: coverArtOverride,
            onDownload: onDownload,
            onRemoveDownload: onRemoveDownload,
            isDownloading: isDownloading
        )
        .padding(.leading, SongTableMetrics.leadingInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .coordinateSpace(.named(SongTableCell.coordinateSpace))
        .contextMenu { menu }
        // Non-nil: the table owns the menu and the selection, so SongRow adds neither.
        .environment(\.selectableListSelection, [])
        .environment(\.songTableClickTargets, clickTargets)
        .environment(\.self, environment)
    }
}

final class SongTableCell: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("SongTableCell")
    nonisolated static let coordinateSpace = "songTableRow"

    private let clickTargets = SongTableClickTargets()
    private let host: SongRowHostingView

    init(content: SongTableRowContent) {
        var content = content
        content.clickTargets = clickTargets
        host = SongRowHostingView(rootView: content)
        super.init(frame: .zero)
        identifier = Self.identifier
        // The table sets the size; nothing about a row's content should resize it.
        host.sizingOptions = []
        host.autoresizingMask = [.width, .height]
        addSubview(host)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layout() {
        super.layout()
        host.frame = bounds
    }

    func configure(_ content: SongTableRowContent) {
        var content = content
        content.clickTargets = clickTargets
        host.rootView = content
    }

    /// Whether a click at `windowPoint` belongs to a part of the row that handles it.
    func takesClick(at windowPoint: NSPoint) -> Bool {
        var point = host.convert(windowPoint, from: nil)
        if !host.isFlipped { point.y = host.bounds.height - point.y }
        return clickTargets.contains(point)
    }

    /// The menu the row's SwiftUI `contextMenu` builds.
    func rowMenu(for event: NSEvent) -> NSMenu? { host.menu(for: event) }
}

/// A row's SwiftUI host. It never takes keyboard focus: the table keeps it, so the arrows and
/// Return keep working after a click on a star or the artist link. Taking focus also cost that
/// first click — the row only reacted to the second one.
final class SongRowHostingView: NSHostingView<SongTableRowContent> {
    override var acceptsFirstResponder: Bool { false }
}

/// Draws the selection the way the SwiftUI lists do: a soft accent wash, not the bold blue bar.
final class SongTableRowView: NSTableRowView {
    static let identifier = NSUserInterfaceItemIdentifier("SongTableRowView")

    override func drawSelection(in dirtyRect: NSRect) {
        guard selectionHighlightStyle != .none else { return }
        NSColor.controlAccentColor.withAlphaComponent(0.22).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: CassetteSpacing.xs, dy: 1), xRadius: 4, yRadius: 4).fill()
    }

    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
}

final class SongNSTableView: NSTableView {
    var onReturn: (() -> Void)?

    /// A view-based table keeps clicks for itself (to select and drag) unless this says yes.
    /// Yes for the parts of a row that handle their own clicks, and for right-clicks, so the
    /// row's SwiftUI context menu opens.
    override func validateProposedFirstResponder(_ responder: NSResponder, for event: NSEvent?) -> Bool {
        if let event, let cell = Self.cell(containing: responder) {
            switch event.type {
            case .rightMouseDown:
                return true
            case .leftMouseDown:
                if event.modifierFlags.contains(.control) || cell.takesClick(at: event.locationInWindow) {
                    return true
                }
            default:
                break
            }
        }
        return super.validateProposedFirstResponder(responder, for: event)
    }

    /// Fallback for a right-click the table receives itself: the clicked row's own menu.
    override func menu(for event: NSEvent) -> NSMenu? {
        let row = row(at: convert(event.locationInWindow, from: nil))
        if row >= 0, let cell = view(atColumn: 0, row: row, makeIfNecessary: false) as? SongTableCell,
           let menu = cell.rowMenu(for: event) {
            return menu
        }
        return super.menu(for: event)
    }

    override func keyDown(with event: NSEvent) {
        // Return and Enter play the selection, as a double-click does.
        if event.keyCode == 36 || event.keyCode == 76, let onReturn {
            onReturn()
            return
        }
        super.keyDown(with: event)
    }

    private static func cell(containing responder: NSResponder) -> SongTableCell? {
        var view = responder as? NSView
        while let current = view {
            if let cell = current as? SongTableCell { return cell }
            view = current.superview
        }
        return nil
    }
}
#endif
