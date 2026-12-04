// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import Observation

/// The "Add to Library" section of search: one "Find" row until the user asks, then the library
/// agent's candidates. The agent is never called before `find`.
@MainActor
@Observable
final class AddToLibraryViewModel {
    enum Phase: Equatable {
        case idle
        case searching
        case results([LibraryAgentCandidate])
        case failed(String)
    }

    /// The agent returns at most this many; the view never shows more.
    static let maxCandidates = 3

    private(set) var phase: Phase = .idle

    /// Bumped by every `find` and `reset`, so an answer that arrives after either is dropped.
    @ObservationIgnored private var generation = 0

    func find(query: String, service: LibraryAgentService) async {
        if case .searching = phase { return }
        generation += 1
        let mine = generation
        phase = .searching
        do {
            let found = try await service.candidates(for: query)
            guard mine == generation else { return }
            phase = .results(Array(found.prefix(Self.maxCandidates)))
        } catch is CancellationError {
            if mine == generation { phase = .idle }
        } catch {
            guard mine == generation else { return }
            phase = .failed(error.localizedDescription)
        }
    }

    /// A new query: back to the single "Find" row.
    func reset() {
        generation += 1
        phase = .idle
    }
}
