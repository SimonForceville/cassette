// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI
#if os(macOS)
import Synchronization
#endif

// Finder-style song lists on macOS: a click selects, ⇧/⌘-click extends, ⌘A selects all, a
// double-click (or Return) plays, the context menu and ⌘⌫ act on the whole selection, and the
// selected rows drag onto a playlist.
//
// A list opts in with `songListSelection(...)` on its `List(selection:)`; each song row calls
// `selectableSongRow(...)`. A row whose list has not opted in keeps the old click-to-play, so
// lists can move over one at a time, and iOS never changes.

extension EnvironmentValues {
    /// The selection of the enclosing selectable song list; nil when the list is not selectable.
    @Entry var selectableListSelection: Set<Int>? = nil
}

extension View {
    /// Marks a song row. `index` is the row's position in the list's `songs`, which is what the
    /// selection holds (not the song id: a playlist can hold the same song twice).
    func selectableSongRow(index: Int, song: DisplayableSong, onTap: @escaping () -> Void) -> some View {
        modifier(SelectableSongRow(index: index, song: song, onTap: onTap))
            #if os(macOS)
            .tag(index)
            #endif
    }

    /// For a `ForEach(songs.indices, id: \.self)`, whose rows already carry their index as the
    /// implicit tag. Leaves out the explicit `.tag`, which could make a library-sized List
    /// resolve every row up front instead of lazily.
    func selectableSongRowTaggedByForEach(index: Int, song: DisplayableSong, onTap: @escaping () -> Void) -> some View {
        modifier(SelectableSongRow(index: index, song: song, onTap: onTap))
    }
}

/// A List that is selectable on macOS (pair it with `songListSelection`) and plain elsewhere,
/// for screens shared between the platforms.
struct SelectableSongsList<Content: View>: View {
    @Binding var selection: Set<Int>
    @ViewBuilder let content: Content

    var body: some View {
        #if os(macOS)
        List(selection: $selection) { content }
        #else
        List { content }
        #endif
    }
}

private struct SelectableSongRow: ViewModifier {
    let index: Int
    let song: DisplayableSong
    let onTap: () -> Void

    @Environment(\.selectableListSelection) private var selection

    func body(content: Content) -> some View {
        #if os(macOS)
        content
            .contentShape(Rectangle())
            // In a selectable list the click belongs to the list (it selects); the gesture stays
            // attached but switched off, so the row's structure never changes with the mode.
            .gesture(TapGesture().onEnded { onTap() }, including: selection == nil ? .all : .subviews)
            .background {
                if selection?.contains(index) == true {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color.accentColor.opacity(0.22))
                }
            }
            .itemProvider { SongDrag.itemProvider(for: song) }
        #else
        content
            .contentShape(Rectangle())
            .onTapGesture(perform: onTap)
        #endif
    }
}

#if os(macOS)

// MARK: - Drag

/// Songs dragged out of a list. The pasteboard carries only `cassette-song:<id>` strings, one per
/// row, which lets AppKit badge the drag with the row count; the drop side looks the full songs
/// up here, since adding to a playlist needs more than the id for its local bookkeeping.
nonisolated enum SongDrag {
    static let prefix = "cassette-song:"
    private static let registry = Mutex<[String: DisplayableSong]>([:])

    static func itemProvider(for song: DisplayableSong) -> NSItemProvider {
        NSItemProvider(object: pasteboardString(for: song) as NSString)
    }

    /// Registers `song` for the drop side and returns the string that stands for it.
    static func pasteboardString(for song: DisplayableSong) -> String {
        registry.withLock { registry in
            // Only ever needs the songs of the drag in flight; keep it from growing forever.
            if registry.count > 2_000 { registry.removeAll() }
            registry[song.id] = song
        }
        return prefix + song.id
    }

    static func songs(from items: [String]) -> [DisplayableSong] {
        registry.withLock { registry in
            items.compactMap { item in
                guard item.hasPrefix(prefix) else { return nil }
                return registry[String(item.dropFirst(prefix.count))]
            }
        }
    }
}

extension View {
    /// Lets songs dragged from a selectable list drop onto this playlist.
    func songDropTarget(playlistId: String, playlistName: String, coverArtId: String?) -> some View {
        modifier(SongDropTarget(playlistId: playlistId, playlistName: playlistName, coverArtId: coverArtId))
    }
}

private struct SongDropTarget: ViewModifier {
    let playlistId: String
    let playlistName: String
    let coverArtId: String?

    @Environment(\.appContainer) private var container
    @State private var isTargeted = false

    func body(content: Content) -> some View {
        content
            .dropDestination(for: String.self) { items, _ in
                let songs = SongDrag.songs(from: items)
                guard !songs.isEmpty, let container, container.serverState.isOnline else { return false }
                Task { await add(songs, using: container) }
                return true
            } isTargeted: { isTargeted = $0 }
            .overlay {
                if isTargeted {
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(Color.accentColor, lineWidth: 2)
                }
            }
    }

    private func add(_ songs: [DisplayableSong], using container: AppContainer) async {
        do {
            let added = songs.map { $0.asSong() }
            try await container.playlistService.addTracks(playlistId: playlistId, songs: added)
            PlaylistUndo.registerAdd(
                playlistId: playlistId,
                playlistName: playlistName,
                songs: added,
                undoManager: PlaylistUndo.windowUndoManager(),
                service: container.playlistService,
                toastService: container.toastService
            )
            container.toastService.showConfirmation(
                songs.count == 1 ? "1 song added" : String(localized: "\(songs.count) songs added"),
                subtitle: playlistName,
                coverArtId: coverArtId,
                action: .navigateToPlaylist(id: playlistId, name: playlistName, coverArtId: coverArtId)
            )
        } catch {
            container.toastService.showError(String(localized: "Failed to add to \(playlistName)"))
        }
    }
}

// MARK: - ⌘⌫

/// What ⌘⌫ (Edit menu) does for the focused list. Published with `focusedValue`, so it exists
/// only while that list has keyboard focus: in a text field ⌘⌫ keeps deleting text.
struct SelectionDeleteCommand {
    let title: String
    let perform: () -> Void
}

extension FocusedValues {
    @Entry var selectionDeleteCommand: SelectionDeleteCommand?
}

/// The Edit menu item behind ⌘⌫.
struct SelectionDeleteMenuButton: View {
    @FocusedValue(\.selectionDeleteCommand) private var command

    var body: some View {
        Button(command?.title ?? String(localized: "Remove from Playlist")) {
            command?.perform()
        }
        .keyboardShortcut(.delete, modifiers: .command)
        .disabled(command == nil)
    }
}

// MARK: - Selectable list

extension View {
    /// Makes a `List(selection: $selection)` of song rows behave like a Finder list.
    /// - Parameters:
    ///   - songs: the rows, in display order; the selection holds positions in it.
    ///   - playbackSource: the playlist the rows are, so playing several of them can record it.
    ///   - onPlay: double-click on one row. Plays the whole list from there, as a click used to.
    ///   - onRemove: removes rows from the playlist; nil outside a playlist.
    func songListSelection(
        songs: [DisplayableSong],
        selection: Binding<Set<Int>>,
        playbackSource: PlaybackSource? = nil,
        onPlay: @escaping (Int) -> Void,
        onRemove: ((Set<Int>) -> Void)? = nil,
        onDownload: ((String) -> Void)? = nil,
        onRemoveDownload: ((String) -> Void)? = nil
    ) -> some View {
        modifier(SongListSelection(
            songs: songs,
            selection: selection,
            playbackSource: playbackSource,
            onPlay: onPlay,
            onRemove: onRemove,
            onDownload: onDownload,
            onRemoveDownload: onRemoveDownload
        ))
    }
}

private struct RowsFingerprint: Equatable {
    let count: Int
    let first: String?
    let last: String?

    init(_ songs: [DisplayableSong]) {
        count = songs.count
        first = songs.first?.id
        last = songs.last?.id
    }
}

struct SongBatch: Identifiable {
    let id = UUID()
    let songs: [DisplayableSong]
}

private struct SongListSelection: ViewModifier {
    let songs: [DisplayableSong]
    @Binding var selection: Set<Int>
    /// The playlist these rows are, when they are one: a multi-row play records it as the queue's origin.
    let playbackSource: PlaybackSource?
    let onPlay: (Int) -> Void
    let onRemove: ((Set<Int>) -> Void)?
    let onDownload: ((String) -> Void)?
    let onRemoveDownload: ((String) -> Void)?

    @Environment(\.appContainer) private var container
    @State private var batchToAdd: SongBatch?
    @State private var pendingRemoval: Set<Int>?
    @FocusState private var isListFocused: Bool


    func body(content: Content) -> some View {
        content
            .environment(\.selectableListSelection, selection)
            .focused($isListFocused)
            .onAppear { SongListSelectAll.installIfNeeded() }
            .onChange(of: isListFocused, initial: true) { _, focused in
                if focused {
                    let count = songs.count
                    let binding = $selection
                    SongListSelectAll.handler = { binding.wrappedValue = Set(0..<count) }
                } else {
                    SongListSelectAll.handler = nil
                }
            }
            .onChange(of: songs.count) { _, count in
                guard isListFocused else { return }
                let binding = $selection
                SongListSelectAll.handler = { binding.wrappedValue = Set(0..<count) }
            }
            .onDisappear { if isListFocused { SongListSelectAll.handler = nil } }
            .contextMenu(forSelectionType: Int.self) { indices in
                SongSelectionMenu(
                    songs: songs,
                    indices: indices,
                    playbackSource: playbackSource,
                    onRemove: onRemove.map { _ in { requestRemoval($0) } },
                    onRemoveOne: onRemove,
                    onDownload: onDownload,
                    onRemoveDownload: onRemoveDownload,
                    onAddToPlaylist: { batchToAdd = SongBatch(songs: $0) }
                )
            } primaryAction: { indices in
                primaryAction(indices)
            }
            .focusedValue(\.selectionDeleteCommand, deleteCommand)
            // Positions mean nothing once the rows change (a removal, a new sort, a reload).
            // Compared by a cheap fingerprint: the Songs screen can hold the whole library.
            .onChange(of: RowsFingerprint(songs)) { selection.removeAll() }
            .sheet(item: $batchToAdd) { batch in
                AddToPlaylistSheet(songs: batch.songs)
            }
            .alert(
                "Remove \(pendingRemoval?.count ?? 0) songs from this playlist?",
                isPresented: Binding(
                    get: { pendingRemoval != nil },
                    set: { if !$0 { pendingRemoval = nil } }
                )
            ) {
                Button("Remove", role: .destructive) {
                    if let indices = pendingRemoval { onRemove?(indices) }
                    pendingRemoval = nil
                }
                Button("Cancel", role: .cancel) { pendingRemoval = nil }
            }
    }

    private func songs(at indices: Set<Int>) -> [DisplayableSong] {
        indices.sorted().compactMap { songs.indices.contains($0) ? songs[$0] : nil }
    }

    private func primaryAction(_ indices: Set<Int>) {
        if indices.count == 1, let index = indices.first {
            onPlay(index)
        } else {
            let picked = songs(at: indices)
            guard !picked.isEmpty else { return }
            Task { try? await container?.playerService.play(tracks: picked, startIndex: 0, source: playbackSource) }
        }
    }

    /// One row removes at once, like the menu item always did. Several ask first: a stray ⌘A ⌘⌫
    /// would otherwise empty the playlist. Undo can bring it back, but a prompt beats a surprise.
    private func requestRemoval(_ indices: Set<Int>) {
        guard !indices.isEmpty else { return }
        if indices.count == 1 {
            onRemove?(indices)
        } else {
            pendingRemoval = indices
        }
    }

    private var deleteCommand: SelectionDeleteCommand? {
        guard onRemove != nil, !selection.isEmpty else { return nil }
        let indices = selection
        return SelectionDeleteCommand(
            title: indices.count == 1
                ? String(localized: "Remove from Playlist")
                : String(localized: "Remove \(indices.count) Songs from Playlist"),
            perform: { requestRemoval(indices) }
        )
    }
}

/// The context menu of a selection of song rows: the single-song menu for one row, batch
/// actions for several. Shared by the SwiftUI lists and the Songs table.
struct SongSelectionMenu: View {
    let songs: [DisplayableSong]
    let indices: Set<Int>
    var playbackSource: PlaybackSource? = nil
    /// Removes several rows from the playlist (asking first); nil outside a playlist.
    var onRemove: ((Set<Int>) -> Void)? = nil
    /// Removes one row at once, as the single-song menu always did.
    var onRemoveOne: ((Set<Int>) -> Void)? = nil
    var onDownload: ((String) -> Void)? = nil
    var onRemoveDownload: ((String) -> Void)? = nil
    let onAddToPlaylist: ([DisplayableSong]) -> Void

    @Environment(\.appContainer) private var container

    private var isOnline: Bool { container?.serverState.isOnline == true }

    var body: some View {
        let picked = indices.sorted().compactMap { songs.indices.contains($0) ? songs[$0] : nil }
        if picked.count == 1, let song = picked.first, let index = indices.first {
            SongContextMenuItems(
                song: song,
                isFavorite: container?.favoritesService.isFavorite(itemType: .song, itemId: song.id) ?? false,
                onDownload: song.isDownloaded ? nil : onDownload.map { download in { download(song.id) } },
                onRemoveDownload: song.isDownloaded ? onRemoveDownload.map { remove in { remove(song.id) } } : nil,
                onRemoveFromPlaylist: onRemoveOne.map { remove in { remove([index]) } },
                onAddToPlaylist: { onAddToPlaylist([$0]) }
            )
        } else if picked.count > 1 {
            multiSongMenu(picked)
        }
    }

    @ViewBuilder
    private func multiSongMenu(_ picked: [DisplayableSong]) -> some View {
        Button {
            Task { try? await container?.playerService.play(tracks: picked, startIndex: 0, source: playbackSource) }
        } label: {
            Label("Play \(picked.count) Songs", systemImage: "play.fill")
        }

        Button {
            Task { await container?.playerService.playNext(picked) }
        } label: {
            Label("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward")
        }

        Button {
            Task { await container?.playerService.addToQueue(picked) }
        } label: {
            Label("Add to Queue", systemImage: "text.append")
        }

        Divider()

        Button {
            onAddToPlaylist(picked)
        } label: {
            Label("Add to Playlist...", systemImage: "music.note.list")
        }
        .disabled(!isOnline)

        if onRemove != nil {
            Divider()
            Button(role: .destructive) {
                onRemove?(indices)
            } label: {
                Label("Remove from Playlist", systemImage: "minus.circle")
            }
        }

        let missing = picked.filter { !$0.isDownloaded }
        if let onDownload, !missing.isEmpty {
            Button {
                for song in missing { onDownload(song.id) }
            } label: {
                Label("Download", systemImage: "arrow.down.circle")
            }
        }

        let downloaded = picked.filter(\.isDownloaded)
        if let onRemoveDownload, !downloaded.isEmpty {
            Button(role: .destructive) {
                for song in downloaded { onRemoveDownload(song.id) }
            } label: {
                Label("Remove Downloads", systemImage: "trash")
            }
        }

        Divider()

        Button {
            let ids = picked.map(\.id)
            Task {
                for id in ids {
                    try? await container?.favoritesService.star(itemType: .song, itemId: id)
                }
            }
        } label: {
            Label("Add to Favorites", systemImage: "star")
        }
        .disabled(!isOnline)
    }
}

// MARK: - Select All

/// ⌘A in a song list, done by Cassette rather than by the List.
///
/// SwiftUI's own Select All on a `List(selection:)` builds the row view of every selected row
/// (`OutlineListCoordinator.onSelectSideEffects` → `viewAtColumn:row:makeIfNecessary:`). On the
/// Songs screen that is the whole library: ⌘A on 9,000 songs froze the app for minutes. While a
/// song list has keyboard focus, this monitor takes ⌘A and the list sets its selection itself.
@MainActor
enum SongListSelectAll {
    /// Set by the focused song list; nil when none has focus, so ⌘A goes its usual way.
    static var handler: (() -> Void)?
    private static var monitor: Any?

    static func installIfNeeded() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            nonisolated(unsafe) let mainThreadEvent = event
            let consumed = MainActor.assumeIsolated { () -> Bool in
                let e = mainThreadEvent
                let mods = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
                    .subtracting([.capsLock, .numericPad, .function])
                guard mods == .command, e.charactersIgnoringModifiers?.lowercased() == "a",
                      let window = e.window, window.isKeyWindow,
                      window.firstResponder is NSTableView,
                      let handler else { return false }
                handler()
                return true
            }
            return consumed ? nil : event
        }
    }
}
#endif
