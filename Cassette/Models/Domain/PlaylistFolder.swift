// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftSonic

/// A folder on the Playlists screen.
///
/// Subsonic has no playlist folders, so this is local to the app and stored per server by
/// ``PlaylistFolderStore``. A playlist belongs to at most one folder; one that is in none sits at
/// the top level.
nonisolated struct PlaylistFolder: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    var name: String
    /// Server playlist ids. May name playlists that no longer exist: they are ignored when the
    /// screen is sectioned and dropped by ``PlaylistFolderStore/prune(existing:)``.
    var playlistIds: [String]
    var isCollapsed: Bool

    init(id: UUID = UUID(), name: String, playlistIds: [String] = [], isCollapsed: Bool = false) {
        self.id = id
        self.name = name
        self.playlistIds = playlistIds
        self.isCollapsed = isCollapsed
    }
}

/// The Playlists screen split into its folders and the playlists that are in none.
///
/// Pure, so the rules are testable without a view: it only arranges what it is given. The caller
/// has already applied the kind filter, so a folder here counts only the playlists on screen.
nonisolated struct PlaylistFolderLayout: Sendable {
    struct Section: Identifiable, Sendable {
        let folder: PlaylistFolder
        /// In the order the server returned them, not the order they were added to the folder.
        let playlists: [Playlist]
        var id: UUID { folder.id }
    }

    /// One per folder, in folder order. A folder whose playlists are all filtered out is still
    /// here, empty, so it can be dropped onto.
    let sections: [Section]
    let ungrouped: [Playlist]

    static func make(playlists: [Playlist], folders: [PlaylistFolder]) -> PlaylistFolderLayout {
        // Should data ever name one playlist in two folders (it cannot through the store), the
        // first folder keeps it, so a playlist is never drawn twice.
        var owner: [String: UUID] = [:]
        for folder in folders {
            for id in folder.playlistIds where owner[id] == nil { owner[id] = folder.id }
        }
        var byFolder: [UUID: [Playlist]] = [:]
        var rest: [Playlist] = []
        for playlist in playlists {
            if let folderId = owner[playlist.id] {
                byFolder[folderId, default: []].append(playlist)
            } else {
                rest.append(playlist)
            }
        }
        return PlaylistFolderLayout(
            sections: folders.map { Section(folder: $0, playlists: byFolder[$0.id] ?? []) },
            ungrouped: rest
        )
    }

    /// The playlists actually drawn, top to bottom: those of expanded folders, then the ungrouped
    /// ones. What keyboard selection and ⇧-click ranges must walk, since a collapsed folder's
    /// playlists are not on screen.
    var onScreen: [Playlist] {
        sections.filter { !$0.folder.isCollapsed }.flatMap(\.playlists) + ungrouped
    }
}
