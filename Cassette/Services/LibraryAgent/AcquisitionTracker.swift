// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import Observation

/// The additions the user started from search, and how far each has got. One instance for the app's
/// lifetime, so a job keeps its state across searches: looking the same album up again shows the job
/// instead of a fresh "Add" button.
///
/// Nothing is polled by the tracker itself. A view that wants fresh states runs `pollUntilSettled`
/// in a `.task`, so polling lasts exactly as long as that view is on screen.
@MainActor
@Observable
final class AcquisitionTracker {
    struct Entry: Equatable {
        let jobId: String
        let title: String
        /// Nil until the first poll answers.
        var job: LibraryAgentJob?
        /// The "Added" toast has been shown.
        var announced = false

        var isFinished: Bool { job?.state.isFinished ?? false }
    }

    /// How often a view on screen asks the agent how its jobs are doing.
    nonisolated static let pollInterval: Duration = .seconds(5)

    private(set) var entries: [String: Entry] = [:]
    /// Candidates whose job is being requested right now.
    private(set) var starting: Set<String> = []

    @ObservationIgnored private let service: LibraryAgentService
    @ObservationIgnored private let onAdded: @MainActor (String) -> Void

    /// - Parameter onAdded: called once per job that ends as done or partial, with the item's title.
    init(service: LibraryAgentService, onAdded: @escaping @MainActor (String) -> Void = { _ in }) {
        self.service = service
        self.onAdded = onAdded
    }

    /// Candidates are matched by what they are called, not by id: the agent forgets ids after an hour.
    nonisolated static func key(title: String, artist: String) -> String {
        let clean = { (text: String) in
            text.trimmingCharacters(in: .whitespacesAndNewlines).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        }
        return clean(title) + "\u{1F}" + clean(artist)
    }

    func entry(for candidate: LibraryAgentCandidate) -> Entry? {
        entries[Self.key(title: candidate.title, artist: candidate.artist)]
    }

    func isStarting(_ candidate: LibraryAgentCandidate) -> Bool {
        starting.contains(Self.key(title: candidate.title, artist: candidate.artist))
    }

    /// Whether any job still needs polling.
    var hasUnfinished: Bool { entries.values.contains { !$0.isFinished } }

    /// Asks the agent to add `candidate`. Throws when the agent refuses; nothing is tracked then.
    func start(_ candidate: LibraryAgentCandidate) async throws {
        let key = Self.key(title: candidate.title, artist: candidate.artist)
        guard !starting.contains(key), entries[key] == nil else { return }
        starting.insert(key)
        defer { starting.remove(key) }
        let jobId = try await service.startAcquisition(candidateId: candidate.id)
        entries[key] = Entry(jobId: jobId, title: candidate.title)
    }

    /// One round: asks the agent about every job that is not finished yet.
    func refresh() async {
        let pending = entries.filter { !$0.value.isFinished }
        for (key, entry) in pending {
            let job: LibraryAgentJob
            do {
                job = try await service.job(id: entry.jobId)
            } catch LibraryAgentError.notFound {
                // The agent dropped the job; waiting longer would never end.
                job = LibraryAgentJob(id: entry.jobId, kind: .acquisition, state: .failed,
                                      message: LibraryAgentError.notFound.localizedDescription)
            } catch {
                continue // A hiccup: the next round asks again.
            }
            guard var current = entries[key], current.jobId == entry.jobId else { continue }
            current.job = job
            if (job.state == .done || job.state == .partial), !current.announced {
                current.announced = true
                onAdded(current.title)
            }
            entries[key] = current
        }
    }

    /// Refreshes every `interval` until no job is left to follow, or the calling task is cancelled.
    func pollUntilSettled(interval: Duration = AcquisitionTracker.pollInterval) async {
        while hasUnfinished {
            do { try await Task.sleep(for: interval) } catch { return }
            await refresh()
        }
    }

    /// The short label for a job's state; nil job means the first answer has not arrived.
    nonisolated static func statusText(for job: LibraryAgentJob?) -> String {
        guard let job else { return String(localized: "Queued") }
        switch job.state {
        case .queued:
            return String(localized: "Queued")
        case .downloading:
            return String(localized: "Downloading…")
        case .importing:
            return String(localized: "Importing…")
        case .done:
            return String(localized: "Added")
        case .partial:
            if let landed = job.landed, let total = job.total {
                return String(localized: "Added \(landed)/\(total)")
            }
            return String(localized: "Added")
        case .failed:
            return String(localized: "Failed")
        case .running, .unknown:
            return String(localized: "Working…")
        }
    }
}
