// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

#if os(macOS)
import AppKit
import SwiftUI

// Finder-style selection on the macOS Playlists screen, in both the grid and the list layout:
// click selects, ⌘-click toggles, ⇧-click extends from the last click, ⌘A selects all, a
// double-click opens, and the context menu and ⌘⌫ act on every selected playlist.
//
// The grid has no native selection, so both layouts share this hand-rolled one rather than the
// list using `List(selection:)`: one behaviour, one code path, and the rows keep their own
// context menu for a single playlist.

extension EnvironmentValues {
    /// Pushes onto the detail column's navigation stack, for views that cannot use a
    /// NavigationLink because a single click must select instead of open.
    @Entry var pushHomeDestination: PushHomeDestinationAction? = nil
    /// The Playlists screen's selection and what can be done with it; nil elsewhere.
    @Entry var playlistSelection: PlaylistSelectionContext? = nil
}

struct PushHomeDestinationAction {
    let push: (HomeDestination) -> Void
    func callAsFunction(_ destination: HomeDestination) { push(destination) }
}

struct PlaylistSelectionContext {
    let selected: Set<String>
    let click: (String) -> Void
    let open: (String) -> Void
    let requestDelete: (Set<String>) -> Void
    let enqueue: (Set<String>, _ playNext: Bool) -> Void
    /// The drag for a cell: the whole selection when the cell is part of it.
    let dragProvider: (String) -> NSItemProvider

    /// Whether a right-click on `id` should act on the whole selection.
    func isPartOfMultiSelection(_ id: String) -> Bool {
        selected.count > 1 && selected.contains(id)
    }
}

/// Pure selection rules, kept apart from the view so they can be tested.
nonisolated enum PlaylistSelectionRules {
    enum Modifier { case none, command, shift }

    /// - Parameters:
    ///   - ordered: every selectable id, in on-screen order (needed for ⇧-click ranges).
    ///   - anchor: the id of the last plain or ⌘ click.
    static func click(
        _ id: String,
        modifier: Modifier,
        selection: Set<String>,
        anchor: String?,
        ordered: [String]
    ) -> (selection: Set<String>, anchor: String?) {
        switch modifier {
        case .command:
            var next = selection
            if next.contains(id) { next.remove(id) } else { next.insert(id) }
            return (next, id)
        case .shift:
            guard let anchor,
                  let from = ordered.firstIndex(of: anchor),
                  let to = ordered.firstIndex(of: id) else { return ([id], id) }
            return (Set(ordered[min(from, to)...max(from, to)]), anchor)
        case .none:
            return ([id], id)
        }
    }
}

extension View {
    /// One playlist in the grid or the list: click selects, double-click opens, selected cells
    /// are highlighted. Without a selection context it does nothing.
    func selectablePlaylistCell(id: String) -> some View {
        modifier(SelectablePlaylistCell(id: id))
    }
}

private struct SelectablePlaylistCell: ViewModifier {
    let id: String
    @Environment(\.playlistSelection) private var selection

    func body(content: Content) -> some View {
        if let selection {
            content
                .padding(CassetteSpacing.xs)
                .background {
                    if selection.selected.contains(id) {
                        RoundedRectangle(cornerRadius: CassetteCornerRadius.standard)
                            .fill(Color.accentColor.opacity(0.22))
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { selection.click(id) }
                // Simultaneous, so the first click of a double-click still selects at once
                // instead of waiting out the double-click interval.
                .simultaneousGesture(TapGesture(count: 2).onEnded { selection.open(id) })
                .onDrag { selection.dragProvider(id) }
        } else {
            content
        }
    }
}

/// The context menu for a right-click inside a multi-playlist selection.
struct PlaylistSelectionMenu: View {
    let context: PlaylistSelectionContext
    /// The folder items, when the screen offers folders.
    var folders: PlaylistFolderActions? = nil

    var body: some View {
        let ids = context.selected
        Button {
            context.enqueue(ids, true)
        } label: {
            Label("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward")
        }
        Button {
            context.enqueue(ids, false)
        } label: {
            Label("Add to Queue", systemImage: "text.append")
        }
        if let folders {
            Divider()
            PlaylistFolderMenuItems(ids: ids, actions: folders)
        }
        Divider()
        Button(role: .destructive) {
            context.requestDelete(ids)
        } label: {
            Label("Delete \(ids.count) Playlists…", systemImage: "trash")
        }
    }
}

/// Everything the Playlists screen's grid or list needs around its cells: the context they read,
/// keyboard focus, ⌘A, Esc, ⌘⌫ and the multi-delete confirmation.
struct PlaylistSelectionChrome: ViewModifier {
    let context: PlaylistSelectionContext
    let orderedIds: [String]
    @Binding var selection: Set<String>
    @Binding var pendingDelete: Set<String>?
    var isFocused: FocusState<Bool>.Binding
    let hasDownloads: (Set<String>) -> Bool
    let onDelete: (_ ids: Set<String>, _ purgeDownloads: Bool) -> Void

    func body(content: Content) -> some View {
        content
            .environment(\.playlistSelection, context)
            .focusable()
            .focusEffectDisabled()
            .focused(isFocused)
            .onKeyPress(characters: CharacterSet(charactersIn: "a"), phases: .down) { press in
                guard press.modifiers.contains(.command) else { return .ignored }
                selection = Set(orderedIds)
                return .handled
            }
            .onKeyPress(.escape) {
                guard !selection.isEmpty else { return .ignored }
                selection = []
                return .handled
            }
            .focusedValue(\.selectionDeleteCommand, deleteCommand)
            // A filter change or a reload can drop selected playlists from the screen.
            .onChange(of: orderedIds) { selection = selection.intersection(orderedIds) }
            .confirmationDialog(
                dialogTitle,
                isPresented: Binding(
                    get: { pendingDelete != nil },
                    set: { if !$0 { pendingDelete = nil } }
                ),
                titleVisibility: .visible
            ) {
                let ids = pendingDelete ?? []
                if hasDownloads(ids) {
                    Button("Delete Playlists Only", role: .destructive) { onDelete(ids, false) }
                    Button("Delete Playlists & Downloads", role: .destructive) { onDelete(ids, true) }
                } else {
                    Button("Delete", role: .destructive) { onDelete(ids, false) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This permanently deletes the playlists from your server. This action cannot be undone.")
            }
    }

    private var dialogTitle: Text {
        let count = pendingDelete?.count ?? 0
        return count == 1 ? Text("Delete Playlist?") : Text("Delete \(count) playlists?")
    }

    private var deleteCommand: SelectionDeleteCommand? {
        guard !selection.isEmpty else { return nil }
        let ids = selection
        return SelectionDeleteCommand(
            title: ids.count == 1
                ? String(localized: "Delete Playlist…")
                : String(localized: "Delete \(ids.count) Playlists…"),
            perform: { pendingDelete = ids }
        )
    }
}

extension NSEvent.ModifierFlags {
    /// The modifier that changes what a click on a selectable item does.
    var selectionModifier: PlaylistSelectionRules.Modifier {
        if contains(.command) { return .command }
        if contains(.shift) { return .shift }
        return .none
    }
}
#endif
