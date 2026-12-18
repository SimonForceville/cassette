// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import Observation

/// What "Complete Album" needs from the library agent, so a test can stand in for it.
@MainActor
protocol AlbumCompleting: AnyObject {
    var displayName: String { get }
    func albumCompletion(albumId: String) async throws -> LibraryAgentAlbumCompletion
}

extension LibraryAgentService: AlbumCompleting {}

/// "Complete Album" on an album page: asks the library agent for the full release of an album the
/// library holds only part of, shows which tracks are missing, and has the agent fetch them.
///
/// Nothing is fetched until the user asks: opening the panel only looks the release up. The download
/// is an ordinary addition, followed by the app's `AcquisitionTracker`, so the same album added from
/// search shows the same job here.
@MainActor
@Observable
final class AlbumCompletionModel {
    enum Phase: Equatable {
        /// The panel is closed.
        case idle
        case loading
        case loaded(LibraryAgentAlbumCompletion)
        case failed(String)
    }

    private(set) var phase: Phase = .idle
    /// Why the agent refused to start the download, shown under the button.
    private(set) var startError: String?

    var isOpen: Bool { phase != .idle }
    var agentName: String { agent.displayName }

    let albumId: String
    let tracker: AcquisitionTracker
    private let agent: any AlbumCompleting

    /// Bumped by `open()` and `close()`, so an answer that arrives after either is dropped.
    @ObservationIgnored private var generation = 0

    init(albumId: String, agent: any AlbumCompleting, tracker: AcquisitionTracker) {
        self.albumId = albumId
        self.agent = agent
        self.tracker = tracker
    }

    /// Looks the full release up (again). A few seconds: the agent searches for it.
    func open() async {
        if phase == .loading { return }
        generation += 1
        let mine = generation
        phase = .loading
        startError = nil
        do {
            let found = try await agent.albumCompletion(albumId: albumId)
            guard mine == generation else { return }
            phase = .loaded(found)
        } catch is CancellationError {
            if mine == generation { phase = .idle }
        } catch LibraryAgentError.notFound {
            // An unknown album, or an agent from before this endpoint: both answer 404.
            guard mine == generation else { return }
            phase = .failed(String(localized: "\(agent.displayName) doesn't know this album, or can't complete albums yet."))
        } catch {
            guard mine == generation else { return }
            phase = .failed(error.localizedDescription)
        }
    }

    func close() {
        generation += 1
        phase = .idle
        startError = nil
    }

    var completion: LibraryAgentAlbumCompletion? {
        if case .loaded(let found) = phase { return found }
        return nil
    }

    var tracks: [LibraryAgentReleaseTrack] { completion?.tracks ?? [] }
    var missing: [LibraryAgentReleaseTrack] { tracks.filter { $0.availability == .new } }
    var onTheirWay: Int { tracks.count { $0.availability == .queued } }
    var inLibrary: Int { tracks.count { $0.availability == .inLibrary } }

    /// The download of this release, whether it was started here or from search.
    var job: AcquisitionTracker.Entry? {
        completion?.candidate.flatMap { tracker.entry(for: $0) }
    }

    var isStarting: Bool {
        completion?.candidate.map { tracker.isStarting($0) } ?? false
    }

    /// Has the agent fetch the missing tracks. The ones the library has are not fetched again.
    func downloadMissing() async {
        guard let candidate = completion?.candidate, !missing.isEmpty else { return }
        startError = nil
        do {
            try await tracker.start(candidate)
        } catch {
            startError = error.localizedDescription
        }
    }

    /// The panel's summary line: "You have 3 · 9 missing · 1 on its way".
    nonisolated static func summary(inLibrary: Int, missing: Int, onTheirWay: Int) -> String {
        var parts = [String(localized: "You have \(inLibrary)")]
        if missing > 0 { parts.append(String(localized: "\(missing) missing")) }
        if onTheirWay > 0 { parts.append(String(localized: "\(onTheirWay) on the way")) }
        return parts.joined(separator: " · ")
    }
}
