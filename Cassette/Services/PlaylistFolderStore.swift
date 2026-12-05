// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import Observation

/// The playlist folders of one server, kept in UserDefaults under a key that includes the server id
/// (the same per-server scoping as ``MoodPreferences``).
///
/// Local on purpose: Subsonic has no folders, and a SwiftData model would cost a schema migration
/// for a handful of small values. The rest of the app only sees this type, so a synced store can
/// replace it later without touching the views.
@MainActor
@Observable
final class PlaylistFolderStore {
    /// In display order. Only this type changes it, so every change is saved.
    private(set) var folders: [PlaylistFolder]

    @ObservationIgnored private let key: String
    @ObservationIgnored private let userDefaults: UserDefaults

    nonisolated static func key(serverId: String) -> String {
        "cassette.playlistFolders.\(serverId)"
    }

    init(serverId: String, userDefaults: UserDefaults = .standard) {
        self.key = Self.key(serverId: serverId)
        self.userDefaults = userDefaults
        // Unreadable data starts the server with no folders rather than failing: folders are
        // a convenience, and the playlists themselves are untouched either way.
        self.folders = userDefaults.data(forKey: key)
            .flatMap { try? JSONDecoder().decode([PlaylistFolder].self, from: $0) } ?? []
    }

    // MARK: - Folders

    /// Appends a folder named `name`, trimmed of surrounding whitespace. Nil when nothing is left.
    ///
    /// Duplicate names are allowed: folders are told apart by id, and suffixing one would rename it
    /// behind the user's back.
    @discardableResult
    func createFolder(name: String) -> PlaylistFolder? {
        guard let name = Self.cleaned(name) else { return nil }
        let folder = PlaylistFolder(name: name)
        folders.append(folder)
        save()
        return folder
    }

    /// Returns false, changing nothing, when the folder is unknown or the new name is blank.
    @discardableResult
    func rename(_ id: UUID, to name: String) -> Bool {
        guard let name = Self.cleaned(name), let index = index(of: id) else { return false }
        folders[index].name = name
        save()
        return true
    }

    /// Removes the folder only. Its playlists are not touched: with the folder gone they are simply
    /// in none, so they come back to the top level.
    func delete(_ id: UUID) {
        guard let index = index(of: id) else { return }
        folders.remove(at: index)
        save()
    }

    func setCollapsed(_ isCollapsed: Bool, for id: UUID) {
        guard let index = index(of: id), folders[index].isCollapsed != isCollapsed else { return }
        folders[index].isCollapsed = isCollapsed
        save()
    }

    // MARK: - Membership

    /// The folder holding `playlistId`, if any.
    func folderId(containing playlistId: String) -> UUID? {
        folders.first { $0.playlistIds.contains(playlistId) }?.id
    }

    /// Puts the playlists in `folderId`, or in none for nil, taking them out of whichever folder
    /// held them. An unknown folder id changes nothing, so a folder deleted mid-drag cannot make
    /// the playlists vanish from the screen.
    func move(playlistIds: some Sequence<String>, toFolder folderId: UUID?) {
        var seen = Set<String>()
        let ids = playlistIds.filter { seen.insert($0).inserted }
        guard !ids.isEmpty else { return }
        if let folderId, index(of: folderId) == nil { return }

        let moving = Set(ids)
        for i in folders.indices {
            folders[i].playlistIds.removeAll { moving.contains($0) }
        }
        if let folderId, let target = index(of: folderId) {
            folders[target].playlistIds.append(contentsOf: ids)
        }
        save()
    }

    /// Forgets playlists the server no longer has. Call it with the ids of a load that succeeded.
    ///
    /// An empty set is ignored: a failed or partial load looks exactly like it, and acting on it
    /// would empty every folder because of one bad response.
    func prune(existing: Set<String>) {
        guard !existing.isEmpty else { return }
        var changed = false
        for i in folders.indices {
            let kept = folders[i].playlistIds.filter(existing.contains)
            if kept.count != folders[i].playlistIds.count {
                folders[i].playlistIds = kept
                changed = true
            }
        }
        if changed { save() }
    }

    // MARK: - Private

    private func index(of id: UUID) -> Int? {
        folders.firstIndex { $0.id == id }
    }

    private static func cleaned(_ name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(folders) else { return }
        userDefaults.set(data, forKey: key)
    }
}
