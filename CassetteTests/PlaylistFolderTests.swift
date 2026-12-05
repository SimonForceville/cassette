// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
import SwiftSonic
@testable import Cassette

private nonisolated func playlist(_ id: String) -> Playlist {
    Playlist(id: id, name: "Playlist \(id)", songCount: 3, duration: 600)
}

/// A UserDefaults suite of the test's own: tests run in parallel, so a shared one would leak
/// state between them. Removed again by the caller when it is done.
private func isolatedDefaults(_ name: String) -> UserDefaults {
    let defaults = UserDefaults(suiteName: name)!
    defaults.removePersistentDomain(forName: name)
    return defaults
}

// MARK: - Store

@Suite("Playlist folder store")
@MainActor
struct PlaylistFolderStoreTests {

    private func makeStore(_ suite: String, serverId: String = "server-a") -> (PlaylistFolderStore, UserDefaults) {
        let defaults = isolatedDefaults(suite)
        return (PlaylistFolderStore(serverId: serverId, userDefaults: defaults), defaults)
    }

    @Test("A new server has no folders")
    func startsEmpty() {
        let (store, defaults) = makeStore("PlaylistFolderStoreTests.startsEmpty")
        defer { defaults.removePersistentDomain(forName: "PlaylistFolderStoreTests.startsEmpty") }
        #expect(store.folders.isEmpty)
    }

    @Test("Creating a folder trims the name and appends it in order")
    func createTrimsAndAppends() throws {
        let suite = "PlaylistFolderStoreTests.create"
        let (store, defaults) = makeStore(suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        let first = try #require(store.createFolder(name: "  Road trips \n"))
        let second = try #require(store.createFolder(name: "Workout"))
        #expect(first.name == "Road trips")
        #expect(first.playlistIds.isEmpty)
        #expect(first.isCollapsed == false)
        #expect(store.folders.map(\.id) == [first.id, second.id])
    }

    @Test("A blank name creates nothing")
    func blankNameIsRefused() {
        let suite = "PlaylistFolderStoreTests.blank"
        let (store, defaults) = makeStore(suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        #expect(store.createFolder(name: "") == nil)
        #expect(store.createFolder(name: "  \t\n") == nil)
        #expect(store.folders.isEmpty)
    }

    @Test("Duplicate names are allowed and stay separate folders")
    func duplicateNamesAllowed() throws {
        let suite = "PlaylistFolderStoreTests.duplicates"
        let (store, defaults) = makeStore(suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        let a = try #require(store.createFolder(name: "Mixes"))
        let b = try #require(store.createFolder(name: "Mixes"))
        #expect(a.id != b.id)
        #expect(store.folders.map(\.name) == ["Mixes", "Mixes"])
    }

    @Test("Renaming trims, and a blank or unknown rename changes nothing")
    func rename() throws {
        let suite = "PlaylistFolderStoreTests.rename"
        let (store, defaults) = makeStore(suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        let folder = try #require(store.createFolder(name: "Old"))
        #expect(store.rename(folder.id, to: "  New  "))
        #expect(store.folders.first?.name == "New")

        #expect(!store.rename(folder.id, to: "   "))
        #expect(!store.rename(UUID(), to: "Other"))
        #expect(store.folders.first?.name == "New")
    }

    @Test("Deleting a folder returns its playlists to the top level and leaves other folders alone")
    func deleteReleasesPlaylists() throws {
        let suite = "PlaylistFolderStoreTests.delete"
        let (store, defaults) = makeStore(suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        let doomed = try #require(store.createFolder(name: "Doomed"))
        let kept = try #require(store.createFolder(name: "Kept"))
        store.move(playlistIds: ["a", "b"], toFolder: doomed.id)
        store.move(playlistIds: ["c"], toFolder: kept.id)

        store.delete(doomed.id)

        #expect(store.folders.map(\.id) == [kept.id])
        #expect(store.folderId(containing: "a") == nil)
        #expect(store.folderId(containing: "b") == nil)
        #expect(store.folderId(containing: "c") == kept.id)
    }

    @Test("Moving into a folder takes the playlist out of its previous one")
    func moveBetweenFolders() throws {
        let suite = "PlaylistFolderStoreTests.move"
        let (store, defaults) = makeStore(suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        let one = try #require(store.createFolder(name: "One"))
        let two = try #require(store.createFolder(name: "Two"))
        store.move(playlistIds: ["a", "b"], toFolder: one.id)
        store.move(playlistIds: ["b", "c"], toFolder: two.id)

        let folders = Dictionary(uniqueKeysWithValues: store.folders.map { ($0.id, $0.playlistIds) })
        #expect(folders[one.id] == ["a"])
        #expect(folders[two.id] == ["b", "c"])
    }

    @Test("Moving to nil takes playlists out of any folder, and repeated ids count once")
    func moveToTopLevel() throws {
        let suite = "PlaylistFolderStoreTests.moveOut"
        let (store, defaults) = makeStore(suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        let folder = try #require(store.createFolder(name: "F"))
        store.move(playlistIds: ["a", "a", "b"], toFolder: folder.id)
        #expect(store.folders.first?.playlistIds == ["a", "b"])

        store.move(playlistIds: ["a"], toFolder: nil)
        #expect(store.folders.first?.playlistIds == ["b"])
    }

    @Test("Moving to a folder that does not exist changes nothing")
    func moveToUnknownFolder() throws {
        let suite = "PlaylistFolderStoreTests.moveUnknown"
        let (store, defaults) = makeStore(suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        let folder = try #require(store.createFolder(name: "F"))
        store.move(playlistIds: ["a"], toFolder: folder.id)
        // E.g. the folder was deleted while a drag was in flight: "a" must not be lost from F.
        store.move(playlistIds: ["a"], toFolder: UUID())
        #expect(store.folderId(containing: "a") == folder.id)
    }

    @Test("Collapsing is remembered per folder")
    func collapse() throws {
        let suite = "PlaylistFolderStoreTests.collapse"
        let (store, defaults) = makeStore(suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        let a = try #require(store.createFolder(name: "A"))
        let b = try #require(store.createFolder(name: "B"))
        store.setCollapsed(true, for: a.id)
        #expect(store.folders.map(\.isCollapsed) == [true, false])
        store.setCollapsed(false, for: a.id)
        store.setCollapsed(true, for: b.id)
        #expect(store.folders.map(\.isCollapsed) == [false, true])
    }

    @Test("Folders, their playlists and the collapsed state survive a relaunch")
    func persistenceRoundTrip() throws {
        let suite = "PlaylistFolderStoreTests.roundTrip"
        let (store, defaults) = makeStore(suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        let folder = try #require(store.createFolder(name: "Road trips"))
        store.move(playlistIds: ["a", "b"], toFolder: folder.id)
        store.setCollapsed(true, for: folder.id)

        let reopened = PlaylistFolderStore(serverId: "server-a", userDefaults: defaults)
        #expect(reopened.folders == store.folders)
        #expect(reopened.folders.first?.playlistIds == ["a", "b"])
        #expect(reopened.folders.first?.isCollapsed == true)
    }

    @Test("Each server has its own folders")
    func perServer() throws {
        let suite = "PlaylistFolderStoreTests.perServer"
        let (storeA, defaults) = makeStore(suite, serverId: "server-a")
        defer { defaults.removePersistentDomain(forName: suite) }

        storeA.createFolder(name: "Only on A")
        let storeB = PlaylistFolderStore(serverId: "server-b", userDefaults: defaults)
        #expect(storeB.folders.isEmpty)
        #expect(PlaylistFolderStore(serverId: "server-a", userDefaults: defaults).folders.count == 1)
    }

    @Test("Unreadable saved data means no folders, not a crash")
    func corruptDataIsIgnored() {
        let suite = "PlaylistFolderStoreTests.corrupt"
        let defaults = isolatedDefaults(suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        defaults.set(Data("not json".utf8), forKey: PlaylistFolderStore.key(serverId: "server-a"))
        #expect(PlaylistFolderStore(serverId: "server-a", userDefaults: defaults).folders.isEmpty)
    }

    // MARK: - Prune

    @Test("Prune drops ids the server no longer has and keeps the rest in order")
    func pruneDropsMissing() throws {
        let suite = "PlaylistFolderStoreTests.prune"
        let (store, defaults) = makeStore(suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        let folder = try #require(store.createFolder(name: "F"))
        store.move(playlistIds: ["a", "gone", "b"], toFolder: folder.id)
        store.prune(existing: ["a", "b", "c"])
        #expect(store.folders.first?.playlistIds == ["a", "b"])

        // And the pruned list is what was saved.
        let reopened = PlaylistFolderStore(serverId: "server-a", userDefaults: defaults)
        #expect(reopened.folders.first?.playlistIds == ["a", "b"])
    }

    @Test("Prune with no playlists at all does nothing: that is what a failed load looks like")
    func pruneIgnoresEmptyLoad() throws {
        let suite = "PlaylistFolderStoreTests.pruneEmpty"
        let (store, defaults) = makeStore(suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        let folder = try #require(store.createFolder(name: "F"))
        store.move(playlistIds: ["a", "b"], toFolder: folder.id)
        store.prune(existing: [])
        #expect(store.folders.first?.playlistIds == ["a", "b"])
    }
}

// MARK: - Layout

@Suite("Playlist folder sectioning")
struct PlaylistFolderLayoutTests {

    @Test("With no folders everything is ungrouped, in server order")
    func noFolders() {
        let layout = PlaylistFolderLayout.make(playlists: ["a", "b", "c"].map(playlist), folders: [])
        #expect(layout.sections.isEmpty)
        #expect(layout.ungrouped.map(\.id) == ["a", "b", "c"])
    }

    @Test("Playlists land in their folder, and the rest stay ungrouped")
    func splits() {
        let f1 = PlaylistFolder(name: "One", playlistIds: ["b", "d"])
        let f2 = PlaylistFolder(name: "Two", playlistIds: ["c"])
        let layout = PlaylistFolderLayout.make(playlists: ["a", "b", "c", "d", "e"].map(playlist), folders: [f1, f2])
        #expect(layout.sections.map(\.folder.id) == [f1.id, f2.id])
        #expect(layout.sections[0].playlists.map(\.id) == ["b", "d"])
        #expect(layout.sections[1].playlists.map(\.id) == ["c"])
        #expect(layout.ungrouped.map(\.id) == ["a", "e"])
    }

    @Test("Inside a folder the server's order wins over the order they were added in")
    func serverOrderInsideFolder() {
        let folder = PlaylistFolder(name: "F", playlistIds: ["c", "a"])
        let layout = PlaylistFolderLayout.make(playlists: ["a", "b", "c"].map(playlist), folders: [folder])
        #expect(layout.sections[0].playlists.map(\.id) == ["a", "c"])
    }

    @Test("A folder whose playlists are all filtered out still appears, empty")
    func emptyFolderStays() {
        let folder = PlaylistFolder(name: "F", playlistIds: ["hidden"])
        let layout = PlaylistFolderLayout.make(playlists: ["a"].map(playlist), folders: [folder])
        #expect(layout.sections.count == 1)
        #expect(layout.sections[0].playlists.isEmpty)
        #expect(layout.ungrouped.map(\.id) == ["a"])
    }

    @Test("Ids of playlists that no longer exist are ignored")
    func staleIdsIgnored() {
        let folder = PlaylistFolder(name: "F", playlistIds: ["gone", "a"])
        let layout = PlaylistFolderLayout.make(playlists: ["a", "b"].map(playlist), folders: [folder])
        #expect(layout.sections[0].playlists.map(\.id) == ["a"])
        #expect(layout.ungrouped.map(\.id) == ["b"])
    }

    @Test("A playlist named by two folders is drawn once, in the first")
    func listedTwiceIsDrawnOnce() {
        let first = PlaylistFolder(name: "First", playlistIds: ["a"])
        let second = PlaylistFolder(name: "Second", playlistIds: ["a"])
        let layout = PlaylistFolderLayout.make(playlists: ["a"].map(playlist), folders: [first, second])
        #expect(layout.sections[0].playlists.map(\.id) == ["a"])
        #expect(layout.sections[1].playlists.isEmpty)
    }

    @Test("On-screen order skips collapsed folders and puts ungrouped playlists last")
    func onScreenOrder() {
        let open = PlaylistFolder(name: "Open", playlistIds: ["b"])
        let closed = PlaylistFolder(name: "Closed", playlistIds: ["c", "d"], isCollapsed: true)
        let alsoOpen = PlaylistFolder(name: "Also open", playlistIds: ["e"])
        let layout = PlaylistFolderLayout.make(
            playlists: ["a", "b", "c", "d", "e"].map(playlist),
            folders: [open, closed, alsoOpen]
        )
        #expect(layout.onScreen.map(\.id) == ["b", "e", "a"])
    }
}

// MARK: - View model

@Suite("Playlist list folders")
@MainActor
struct PlaylistListFolderViewModelTests {

    private func emptyStarred() throws -> Starred2 {
        try JSONDecoder().decode(Starred2.self, from: Data("{}".utf8))
    }

    private func makeViewModel(
        playlists: [String],
        defaults: UserDefaults
    ) throws -> (PlaylistListViewModel, LibraryStub) {
        let stub = LibraryStub(playlists: playlists.map(playlist), starred: try emptyStarred())
        let vm = PlaylistListViewModel(libraryService: stub, userDefaults: defaults)
        vm.applyFilter(hiddenKinds: [], classifier: PlaylistClassifier(moodPlaylistIds: []))
        return (vm, stub)
    }

    @Test("A successful load prunes playlists the server no longer has")
    func loadPrunes() async throws {
        let suite = "PlaylistListFolderViewModelTests.loadPrunes"
        let defaults = isolatedDefaults(suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let (vm, _) = try makeViewModel(playlists: ["a", "b"], defaults: defaults)
        let serverId = UUID()
        vm.applyFolders(serverId: serverId)
        let folder = try #require(vm.folderStore?.createFolder(name: "F"))
        vm.folderStore?.move(playlistIds: ["a", "gone"], toFolder: folder.id)

        await vm.load()

        #expect(vm.folderStore?.folders.first?.playlistIds == ["a"])
    }

    @Test("A failed load leaves the folders as they were")
    func failedLoadDoesNotPrune() async throws {
        let suite = "PlaylistListFolderViewModelTests.failedLoad"
        let defaults = isolatedDefaults(suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let (vm, stub) = try makeViewModel(playlists: ["a"], defaults: defaults)
        vm.applyFolders(serverId: UUID())
        let folder = try #require(vm.folderStore?.createFolder(name: "F"))
        vm.folderStore?.move(playlistIds: ["a", "b"], toFolder: folder.id)

        stub.playlistsFailure = URLError(.notConnectedToInternet)
        await vm.load()

        #expect(vm.error != nil)
        #expect(vm.folderStore?.folders.first?.playlistIds == ["a", "b"])
    }

    @Test("An empty successful load does not empty the folders either")
    func emptyLoadDoesNotPrune() async throws {
        let suite = "PlaylistListFolderViewModelTests.emptyLoad"
        let defaults = isolatedDefaults(suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let (vm, _) = try makeViewModel(playlists: [], defaults: defaults)
        vm.applyFolders(serverId: UUID())
        let folder = try #require(vm.folderStore?.createFolder(name: "F"))
        vm.folderStore?.move(playlistIds: ["a"], toFolder: folder.id)

        await vm.load()

        #expect(vm.folderStore?.folders.first?.playlistIds == ["a"])
    }

    @Test("Folders follow the active server, and re-applying the same server keeps the store")
    func foldersFollowServer() async throws {
        let suite = "PlaylistListFolderViewModelTests.server"
        let defaults = isolatedDefaults(suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let (vm, _) = try makeViewModel(playlists: ["a"], defaults: defaults)
        let serverA = UUID()
        let serverB = UUID()

        vm.applyFolders(serverId: serverA)
        vm.folderStore?.createFolder(name: "On A")
        let storeA = vm.folderStore
        vm.applyFolders(serverId: serverA)
        #expect(vm.folderStore === storeA)

        vm.applyFolders(serverId: serverB)
        #expect(vm.folderStore?.folders.isEmpty == true)
        vm.applyFolders(serverId: serverA)
        #expect(vm.folderStore?.folders.map(\.name) == ["On A"])
    }

    @Test("On-screen playlists skip collapsed folders and respect the kind filter")
    func onScreenFollowsCollapseAndFilter() async throws {
        let suite = "PlaylistListFolderViewModelTests.onScreen"
        let defaults = isolatedDefaults(suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let (vm, _) = try makeViewModel(playlists: ["u1", "u2", "u3"], defaults: defaults)
        vm.applyFolders(serverId: UUID())
        await vm.load()
        let folder = try #require(vm.folderStore?.createFolder(name: "F"))
        vm.folderStore?.move(playlistIds: ["u1", "u2"], toFolder: folder.id)
        #expect(vm.onScreenPlaylists.map(\.id) == ["u1", "u2", "u3"])

        vm.folderStore?.setCollapsed(true, for: folder.id)
        #expect(vm.onScreenPlaylists.map(\.id) == ["u3"])
    }
}
