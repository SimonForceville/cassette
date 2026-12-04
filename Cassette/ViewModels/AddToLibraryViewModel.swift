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

    /// The agent returns up to 3 tracks, then up to 3 albums; the view never shows more.
    static let maxCandidates = 6

    /// A candidate's second line: "Artist · Album" for a track, "Artist · EP · 2004" for an album.
    nonisolated static func subtitle(for candidate: LibraryAgentCandidate) -> String {
        var parts = [candidate.artist]
        switch candidate.kind {
        case .track:
            parts.append(candidate.album ?? "")
        case .album:
            switch candidate.recordType?.lowercased() {
            case "ep": parts.append(String(localized: "EP"))
            case "single": parts.append(String(localized: "Single"))
            case "compile", "compilation": parts.append(String(localized: "Compilation"))
            default: parts.append(String(localized: "Album"))
            }
        }
        if let year = candidate.year { parts.append(String(year)) }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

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
