// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import SwiftSonic

protocol PlaylistServiceProtocol: AnyObject, Sendable {
    func listPlaylists() async throws -> [Playlist]
    func getPlaylist(id: String) async throws -> PlaylistWithSongs
    @discardableResult
    func createPlaylist(name: String, description: String?) async throws -> PlaylistWithSongs
    func renamePlaylist(id: String, newName: String) async throws
    func updateDescription(id: String, description: String) async throws
    func addTracks(playlistId: String, songs: [Song]) async throws
    func removeTracks(playlistId: String, indices: [Int]) async throws
    func reorderTracks(playlistId: String, orderedSongIds: [String]) async throws
    /// Undo of an add. Reads the playlist fresh from the server and removes its last `songIds.count` entries only
    /// when they are exactly `songIds`, in order. Returns false, changing nothing, when they are not: the playlist
    /// was edited since, and removing by position would take out the wrong songs.
    func removeAppendedTracks(playlistId: String, songIds: [String]) async throws -> Bool
    /// Undo of a remove (and redo of it): writes `orderedSongIds` as the whole playlist, the way `reorderTracks`
    /// does, then drops the cached copies, since the song count and duration changed too. `restoredSongs` are the
    /// songs this brings back; a downloaded playlist downloads them again.
    func restoreTracks(playlistId: String, orderedSongIds: [String], restoredSongs: [Song]) async throws
    /// Deletes the playlist on the server. `purgeDownloads`: when true, also removes the downloaded files and the
    /// client-side cover choice for this playlist; when false, the server delete keeps any local downloads (an
    /// intentional offline orphan). Local state is only touched after a confirmed server delete.
    func deletePlaylist(id: String, purgeDownloads: Bool) async throws
    /// Drops the cached playlist list, so the next `listPlaylists()` asks the server. For a playlist made by
    /// something other than this service (the library agent), which the cache cannot know about.
    func invalidatePlaylistList() async
}

extension PlaylistServiceProtocol {
    func invalidatePlaylistList() async {}
}
