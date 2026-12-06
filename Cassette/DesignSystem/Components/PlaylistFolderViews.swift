// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

// The pieces of playlist folders that draw something: the section header, the "Move to Folder"
// menu items, the naming sheet and the drop target. Only the drop target is macOS-only (there is
// no playlist drag on iOS); everything else serves both platforms' Playlists screen.

// MARK: - Actions

/// What the context menus of the Playlists screen can do with folders. Set by the screen, read by
/// its cells, so a cell needs no knowledge of the store.
struct PlaylistFolderActions {
    let folders: [PlaylistFolder]
    /// Puts the playlists in a folder, or in none for nil.
    let move: (_ ids: Set<String>, _ folderId: UUID?) -> Void
    /// Asks for a name, creates the folder, then moves the playlists into it.
    let newFolder: (_ ids: Set<String>) -> Void
}

extension EnvironmentValues {
    /// The Playlists screen's folder actions; nil elsewhere.
    @Entry var playlistFolderActions: PlaylistFolderActions? = nil
}

// MARK: - Menu items

/// "Move to Folder", and "Remove from Folder" when the playlists are in one. For a selection the
/// checkmark shows only when every playlist is already in that folder.
struct PlaylistFolderMenuItems: View {
    let ids: Set<String>
    let actions: PlaylistFolderActions

    var body: some View {
        Menu {
            ForEach(actions.folders) { folder in
                Toggle(folder.name, isOn: Binding(
                    get: { !ids.isEmpty && ids.isSubset(of: folder.playlistIds) },
                    set: { _ in actions.move(ids, folder.id) }
                ))
            }
            if !actions.folders.isEmpty { Divider() }
            Button("New Folder…") { actions.newFolder(ids) }
        } label: {
            Label("Move to Folder", systemImage: "folder")
        }
        if actions.folders.contains(where: { !ids.isDisjoint(with: $0.playlistIds) }) {
            Button {
                actions.move(ids, nil)
            } label: {
                Label("Remove from Folder", systemImage: "folder.badge.minus")
            }
        }
    }
}

// MARK: - Header

/// A folder's header row: a click anywhere on it shows or hides the folder's playlists.
struct PlaylistFolderHeader: View {
    let name: String
    /// Playlists of this folder that pass the current filter.
    let count: Int
    let isCollapsed: Bool
    let onToggle: () -> Void
    /// Nil where the screen offers no folder editing: the context menu then has nothing to offer.
    let onRename: (() -> Void)?
    let onDelete: (() -> Void)?
    /// Playlists dropped on the header (macOS drag and drop).
    var onDropPlaylists: (([String]) -> Void)? = nil

    var body: some View {
        Button(action: onToggle) {
            HStack(spacing: CassetteSpacing.s) {
                Image(systemName: "chevron.right")
                    .font(.cassetteCaption)
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isCollapsed ? 0 : 90))
                    .frame(width: CassetteSpacing.m)
                Image(systemName: "folder")
                    .foregroundStyle(.secondary)
                Text(name)
                    .font(.cassetteSectionTitle)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text("\(count)")
                    .font(.cassetteCaption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            if let onRename {
                Button("Rename…", action: onRename)
            }
            if let onDelete {
                if onRename != nil { Divider() }
                // Folders exist only in this app: deleting one never touches the server.
                Button("Delete Folder (Keeps Playlists)", role: .destructive, action: onDelete)
            }
        }
        .help(isCollapsed ? "Show this folder's playlists" : "Hide this folder's playlists")
        .accessibilityLabel(Text("\(name), \(count) playlists"))
        .accessibilityValue(Text(isCollapsed ? "Collapsed" : "Expanded"))
        .playlistFolderDropTarget(onDropPlaylists)
    }
}

// MARK: - Naming sheet

/// One left-aligned field, Return confirms, Escape cancels. Deliberately not a grouped `Form`: on
/// macOS that right-aligns the field and hides a trailing space while the user types.
struct PlaylistFolderNameSheet: View {
    let title: LocalizedStringKey
    let confirmLabel: LocalizedStringKey
    let onSubmit: (String) -> Void

    @State private var name: String
    @State private var didSubmit = false
    @FocusState private var isFocused: Bool
    @Environment(\.dismiss) private var dismiss

    private static let sheetWidth: CGFloat = 320

    init(
        title: LocalizedStringKey,
        confirmLabel: LocalizedStringKey,
        initialName: String = "",
        onSubmit: @escaping (String) -> Void
    ) {
        self.title = title
        self.confirmLabel = confirmLabel
        self.onSubmit = onSubmit
        _name = State(initialValue: initialName)
    }

    private var canSubmit: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: CassetteSpacing.m) {
            Text(title)
                .font(.cassetteSectionTitle)
            TextField("Folder Name", text: $name)
                .textFieldStyle(.roundedBorder)
                .focused($isFocused)
                .onSubmit(submit)
            HStack(spacing: CassetteSpacing.s) {
                Spacer(minLength: 0)
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(confirmLabel, action: submit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSubmit)
            }
        }
        .padding(CassetteSpacing.xl)
        #if os(macOS)
        .frame(width: Self.sheetWidth)
        #else
        .frame(maxWidth: .infinity, alignment: .leading)
        #endif
        .onAppear { isFocused = true }
    }

    /// Return reaches both the field and the default button; only the first counts.
    private func submit() {
        guard canSubmit, !didSubmit else { return }
        didSubmit = true
        onSubmit(name)
        dismiss()
    }
}

// MARK: - Drop target

extension View {
    /// Lets playlists dragged from the Playlists screen (see `PlaylistDrag`) drop here. Anything
    /// else dragged over it, such as songs, is refused. A nil handler makes it inert, and on iOS
    /// it always is: there is no playlist drag there.
    func playlistFolderDropTarget(_ onDrop: (([String]) -> Void)?) -> some View {
        #if os(macOS)
        modifier(PlaylistFolderDropTarget(onDrop: onDrop))
        #else
        self
        #endif
    }
}

#if os(macOS)

private struct PlaylistFolderDropTarget: ViewModifier {
    let onDrop: (([String]) -> Void)?
    @State private var isTargeted = false

    func body(content: Content) -> some View {
        if let onDrop {
            content
                .dropDestination(for: String.self) { items, _ in
                    let ids = PlaylistDrag.playlists(from: items).map(\.id)
                    guard !ids.isEmpty else { return false }
                    onDrop(ids)
                    return true
                } isTargeted: { isTargeted = $0 }
                .overlay {
                    if isTargeted {
                        RoundedRectangle(cornerRadius: CassetteCornerRadius.standard)
                            .strokeBorder(Color.accentColor, lineWidth: 2)
                            .allowsHitTesting(false)
                    }
                }
        } else {
            content
        }
    }
}
#endif
