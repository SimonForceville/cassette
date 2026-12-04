// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Testing
import Foundation
import SwiftSonic
@testable import Cassette

/// Records what the undo helper asks the server to do.
@MainActor
private final class UndoPlaylistStub: PlaylistServiceProtocol {
    enum Call: Equatable {
        case add(playlistId: String, songIds: [String])
        case remove(playlistId: String, indices: [Int])
        case reorder(playlistId: String, order: [String])
        case removeAppended(playlistId: String, songIds: [String])
        case restore(playlistId: String, order: [String], restored: [String])
    }

    private(set) var calls: [Call] = []
    /// What `removeAppendedTracks` answers: false means the playlist was edited since.
    var removeAppendedResult = true

    func listPlaylists() async throws -> [Playlist] { throw URLError(.unknown) }
    func getPlaylist(id: String) async throws -> PlaylistWithSongs { throw URLError(.unknown) }
    @discardableResult
    func createPlaylist(name: String, description: String?) async throws -> PlaylistWithSongs { throw URLError(.unknown) }
    func renamePlaylist(id: String, newName: String) async throws {}
    func updateDescription(id: String, description: String) async throws {}
    func addTracks(playlistId: String, songs: [Song]) async throws {
        calls.append(.add(playlistId: playlistId, songIds: songs.map(\.id)))
    }
    func removeTracks(playlistId: String, indices: [Int]) async throws {
        calls.append(.remove(playlistId: playlistId, indices: indices))
    }
    func reorderTracks(playlistId: String, orderedSongIds: [String]) async throws {
        calls.append(.reorder(playlistId: playlistId, order: orderedSongIds))
    }
    func removeAppendedTracks(playlistId: String, songIds: [String]) async throws -> Bool {
        calls.append(.removeAppended(playlistId: playlistId, songIds: songIds))
        return removeAppendedResult
    }
    func restoreTracks(playlistId: String, orderedSongIds: [String], restoredSongs: [Song]) async throws {
        calls.append(.restore(playlistId: playlistId, order: orderedSongIds, restored: restoredSongs.map(\.id)))
    }
    func deletePlaylist(id: String, purgeDownloads: Bool) async throws {}
}

/// Serialized: the helper keeps its latest task in a static, which parallel tests would overwrite.
@Suite("PlaylistUndo", .serialized)
@MainActor
struct PlaylistUndoTests {

    private func songs(_ ids: String...) -> [Song] { ids.map { Song(id: $0, title: $0) } }

    /// Grouping is explicit so the test controls when an edit is "done", without a run loop.
    private func makeManager() -> UndoManager {
        let manager = UndoManager()
        manager.groupsByEvent = false
        return manager
    }

    private func inGroup(_ manager: UndoManager, _ body: () -> Void) {
        manager.beginUndoGrouping()
        body()
        manager.endUndoGrouping()
    }

    /// Waits for the server call the last undo or redo started. No sleeping: when this returns, it ran.
    private func settle() async {
        await PlaylistUndo.lastTask?.value
    }

    // MARK: Helper

    @Test("undoing an add removes exactly the added songs; redoing adds them again")
    func addUndoRedo() async {
        let stub = UndoPlaylistStub()
        let toast = ToastService()
        let manager = makeManager()
        var changedPlaylists: [String] = []
        let observer = NotificationCenter.default.addObserver(forName: .cassettePlaylistContentsChanged, object: nil, queue: nil) { note in
            // Other suites post the same app-wide notification while this one runs: count only this test's playlist.
            if let id = note.userInfo?["playlistId"] as? String, id == "undo-add" {
                MainActor.assumeIsolated { changedPlaylists.append(id) }
            }
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        inGroup(manager) {
            PlaylistUndo.registerAdd(
                playlistId: "undo-add", playlistName: "Mixtape", songs: songs("a", "b"),
                undoManager: manager, service: stub, toastService: toast
            )
        }
        #expect(manager.canUndo)
        #expect(manager.undoActionName == "Add to Playlist")
        #expect(stub.calls.isEmpty, "registering alone touches nothing")

        manager.undo()
        await settle()
        #expect(stub.calls == [.removeAppended(playlistId: "undo-add", songIds: ["a", "b"])])
        #expect(manager.canRedo)
        #expect(!manager.canUndo)
        #expect(manager.redoActionName == "Add to Playlist")
        #expect(changedPlaylists == ["undo-add"], "screens are told to reload")
        #expect(toast.current?.style == .success)
        #expect(toast.current?.subtitle == "Mixtape")

        manager.redo()
        await settle()
        #expect(stub.calls.last == .add(playlistId: "undo-add", songIds: ["a", "b"]))
        #expect(manager.canUndo, "a redone edit can be undone again")
        #expect(changedPlaylists == ["undo-add", "undo-add"])
    }

    @Test("undoing a remove restores the previous order and the removed songs; redoing writes the order without them")
    func removeUndoRedo() async {
        let stub = UndoPlaylistStub()
        let manager = makeManager()

        inGroup(manager) {
            PlaylistUndo.registerRemove(
                playlistId: "undo-remove", playlistName: "Mixtape",
                orderBefore: ["a", "b", "c"], orderAfter: ["a"], removed: songs("b", "c"),
                undoManager: manager, service: stub, toastService: ToastService()
            )
        }
        #expect(manager.undoActionName == "Remove from Playlist")

        manager.undo()
        await settle()
        #expect(stub.calls == [.restore(playlistId: "undo-remove", order: ["a", "b", "c"], restored: ["b", "c"])])

        manager.redo()
        await settle()
        #expect(stub.calls.last == .restore(playlistId: "undo-remove", order: ["a"], restored: []))
        #expect(manager.canUndo)
    }

    @Test("undoing a reorder writes the previous order; redoing writes the new one")
    func reorderUndoRedo() async {
        let stub = UndoPlaylistStub()
        let manager = makeManager()

        inGroup(manager) {
            PlaylistUndo.registerReorder(
                playlistId: "undo-reorder", playlistName: "Mixtape",
                orderBefore: ["a", "b", "c"], orderAfter: ["c", "a", "b"],
                undoManager: manager, service: stub, toastService: ToastService()
            )
        }
        #expect(manager.undoActionName == "Reorder Playlist")

        manager.undo()
        await settle()
        #expect(stub.calls == [.reorder(playlistId: "undo-reorder", order: ["a", "b", "c"])])

        manager.redo()
        await settle()
        #expect(stub.calls.last == .reorder(playlistId: "undo-reorder", order: ["c", "a", "b"]))
    }

    @Test("a nil undo manager registers nothing")
    func nilManagerRegistersNothing() {
        let stub = UndoPlaylistStub()
        let probe = makeManager()
        PlaylistUndo.registerAdd(
            playlistId: "undo-nil", playlistName: "Mixtape", songs: songs("a"),
            undoManager: nil, service: stub, toastService: ToastService()
        )
        PlaylistUndo.registerRemove(
            playlistId: "undo-nil", playlistName: "Mixtape", orderBefore: ["a"], orderAfter: [], removed: songs("a"),
            undoManager: nil, service: stub, toastService: ToastService()
        )
        PlaylistUndo.registerReorder(
            playlistId: "undo-nil", playlistName: "Mixtape", orderBefore: ["a", "b"], orderAfter: ["b", "a"],
            undoManager: nil, service: stub, toastService: ToastService()
        )
        #expect(!probe.canUndo, "nothing leaked into another manager")
        #expect(stub.calls.isEmpty)
    }

    @Test("an add undo refused because the playlist changed shows an error and leaves no redo behind")
    func addUndoRefused() async {
        let stub = UndoPlaylistStub()
        stub.removeAppendedResult = false
        let toast = ToastService()
        let manager = makeManager()
        inGroup(manager) {
            PlaylistUndo.registerAdd(
                playlistId: "undo-refused", playlistName: "Mixtape", songs: songs("a"),
                undoManager: manager, service: stub, toastService: toast
            )
        }

        manager.undo()
        await settle()

        #expect(stub.calls == [.removeAppended(playlistId: "undo-refused", songIds: ["a"])])
        #expect(toast.current?.style == .error)
        #expect(!manager.canRedo, "the redo would add songs that were never removed")
    }

    // MARK: Call sites

    private func makeDetailVM(
        stub: UndoPlaylistStub,
        manager: UndoManager?
    ) async -> (vm: PlaylistDetailViewModel, cleanUp: () -> Void) {
        let playlistId = "undo-vm-\(UUID().uuidString)"
        let state = ServerState()
        state.isOnline = true
        state.activeServer = ServerSnapshot(from: ServerConfig(
            displayName: "S", baseURL: "https://s.example.com", username: "u", isActive: true
        ))
        let library = PSLibraryStub()
        library.playlistResult = PlaylistWithSongs(
            id: playlistId, name: "Mixtape", songCount: 3, duration: 0,
            entry: songs("s1", "s2", "s3")
        )
        let vm = PlaylistDetailViewModel(
            playlistId: playlistId,
            libraryService: library,
            downloadService: PSDownloadStub(),
            playlistService: stub,
            toastService: ToastService(),
            serverState: state,
            undoManagerProvider: { manager }
        )
        await vm.load()
        return (vm, { UserDefaults.standard.removeObject(forKey: "cassette.playlistSort.\(playlistId)") })
    }

    @Test("removing rows from a playlist can be undone with the previous order")
    func detailRemoveRegistersUndo() async {
        let stub = UndoPlaylistStub()
        let manager = makeManager()
        let (vm, cleanUp) = await makeDetailVM(stub: stub, manager: manager)
        defer { cleanUp() }

        manager.beginUndoGrouping()
        await vm.removeTracks(atDisplayed: [0, 2])
        manager.endUndoGrouping()
        #expect(vm.songs.map(\.id) == ["s2"])
        #expect(manager.undoActionName == "Remove from Playlist")

        manager.undo()
        await settle()
        guard case .restore(_, let order, let restored)? = stub.calls.last else {
            Issue.record("expected a restore call, got \(stub.calls)")
            return
        }
        #expect(order == ["s1", "s2", "s3"])
        #expect(restored.sorted() == ["s1", "s3"])
    }

    @Test("a single removal registers an undo too")
    func detailSingleRemoveRegistersUndo() async {
        let stub = UndoPlaylistStub()
        let manager = makeManager()
        let (vm, cleanUp) = await makeDetailVM(stub: stub, manager: manager)
        defer { cleanUp() }

        manager.beginUndoGrouping()
        await vm.removeTrack(at: 1)
        manager.endUndoGrouping()

        manager.undo()
        await settle()
        guard case .restore(_, let order, let restored)? = stub.calls.last else {
            Issue.record("expected a restore call, got \(stub.calls)")
            return
        }
        #expect(order == ["s1", "s2", "s3"])
        #expect(restored == ["s2"])
    }

    @Test("a drag reorder can be undone with the previous order")
    func detailMoveRegistersUndo() async {
        let stub = UndoPlaylistStub()
        let manager = makeManager()
        let (vm, cleanUp) = await makeDetailVM(stub: stub, manager: manager)
        defer { cleanUp() }

        manager.beginUndoGrouping()
        await vm.moveTracks(from: IndexSet(integer: 2), to: 0)
        manager.endUndoGrouping()
        #expect(vm.songs.map(\.id) == ["s3", "s1", "s2"])
        #expect(manager.undoActionName == "Reorder Playlist")

        manager.undo()
        await settle()
        guard case .reorder(_, let order)? = stub.calls.last else {
            Issue.record("expected a reorder call, got \(stub.calls)")
            return
        }
        #expect(order == ["s1", "s2", "s3"])
    }

    @Test("without an undo manager the edit itself still works")
    func detailWithoutManager() async {
        let stub = UndoPlaylistStub()
        let (vm, cleanUp) = await makeDetailVM(stub: stub, manager: nil)
        defer { cleanUp() }
        await vm.removeTracks(atDisplayed: [1])
        #expect(vm.songs.map(\.id) == ["s1", "s3"])
        #expect(stub.calls.count == 1)
    }

    @Test("adding songs from the Add to Playlist sheet registers an undo that removes them")
    func addToPlaylistRegistersUndo() async {
        let stub = UndoPlaylistStub()
        let manager = makeManager()
        let toast = ToastService()
        let vm = AddToPlaylistViewModel(
            songs: songs("a", "b").map { DisplayableSong(from: $0) },
            playlistService: stub,
            toastService: toast,
            undoManagerProvider: { manager }
        )
        let playlist = Playlist(
            id: "undo-sheet", name: "Mixtape", songCount: 0, duration: 0, comment: nil, owner: nil,
            isPublic: nil, created: nil, changed: nil, coverArt: nil
        )

        manager.beginUndoGrouping()
        let added = await vm.forceAdd(to: playlist)
        manager.endUndoGrouping()
        #expect(added)
        #expect(manager.undoActionName == "Add to Playlist")

        manager.undo()
        await settle()
        #expect(stub.calls == [
            .add(playlistId: "undo-sheet", songIds: ["a", "b"]),
            .removeAppended(playlistId: "undo-sheet", songIds: ["a", "b"]),
        ])
    }
}
