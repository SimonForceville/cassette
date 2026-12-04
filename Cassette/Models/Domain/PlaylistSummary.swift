// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation

/// What a playlist's header says about it as a whole: the song it was built from, how long it is, and how
/// its tracks sound according to their tags.
nonisolated struct PlaylistSummary: Equatable, Sendable {
    /// One track's share of the summary.
    nonisolated struct Track: Equatable, Sendable {
        var duration: TimeInterval = 0
        var bpm: Int?
        /// The MOOD tags as the server gives them, prefixed ones ("energy:high") included.
        var moods: [String] = []
    }

    /// Moods named at most.
    static let maxMoods = 3
    /// A mood is named when at least this share of the tracks that have mood tags carries it.
    static let minMoodShare = 0.25

    /// The song the playlist was built from, when its comment says so.
    let seed: String?
    let duration: TimeInterval
    /// The most common plain mood tags, most common first.
    let moods: [String]
    /// The mean tempo of the tracks that have one, outliers left out. Nil when no track has a tempo.
    let bpm: Int?

    init(comment: String?, tracks: [Track]) {
        seed = Self.seed(in: comment)
        duration = tracks.reduce(0) { $0 + $1.duration }
        moods = Self.commonMoods(tracks.map(\.moods))
        bpm = Self.typicalBPM(tracks.compactMap(\.bpm))
    }

    // MARK: - Seed

    /// A library agent that builds a playlist from a song writes "like <song>" as one of the " · " separated
    /// parts of the playlist's comment (see docs/library-agent-api.md).
    static func seed(in comment: String?) -> String? {
        guard let comment else { return nil }
        for part in comment.components(separatedBy: " · ") {
            let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.lowercased().hasPrefix("like ") else { continue }
            let seed = trimmed.dropFirst("like ".count).trimmingCharacters(in: .whitespacesAndNewlines)
            if !seed.isEmpty { return seed }
        }
        return nil
    }

    // MARK: - Mood

    /// Each track counts once per mood, whatever its casing; prefixed tags ("energy:high") are not moods.
    static func commonMoods(_ tagsPerTrack: [[String]]) -> [String] {
        var counts: [String: Int] = [:]
        var tagged = 0
        for tags in tagsPerTrack {
            let plain = Set(tags.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                .filter { !$0.isEmpty && !$0.contains(":") })
            guard !plain.isEmpty else { continue }
            tagged += 1
            for mood in plain { counts[mood, default: 0] += 1 }
        }
        guard tagged > 0 else { return [] }
        let needed = Double(tagged) * minMoodShare
        return counts
            .filter { Double($0.value) >= needed }
            .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .prefix(maxMoods)
            .map(\.key)
    }

    // MARK: - Tempo

    /// The mean of the tempos inside Tukey's fences (1.5 × the interquartile range beyond the quartiles), so
    /// a few tracks read at half or double tempo do not pull the figure. Fewer than four tempos are averaged
    /// as they are.
    static func typicalBPM(_ values: [Int]) -> Int? {
        let sorted = values.filter { $0 > 0 }.map(Double.init).sorted()
        guard !sorted.isEmpty else { return nil }
        var kept = sorted
        if sorted.count >= 4 {
            let q1 = quantile(sorted, 0.25)
            let q3 = quantile(sorted, 0.75)
            let reach = 1.5 * (q3 - q1)
            kept = sorted.filter { $0 >= q1 - reach && $0 <= q3 + reach }
        }
        return Int((kept.reduce(0, +) / Double(kept.count)).rounded())
    }

    /// Linear interpolation between the two nearest values of a sorted, non-empty list.
    private static func quantile(_ sorted: [Double], _ q: Double) -> Double {
        let position = q * Double(sorted.count - 1)
        let lower = Int(position.rounded(.down))
        let upper = min(lower + 1, sorted.count - 1)
        return sorted[lower] + (sorted[upper] - sorted[lower]) * (position - Double(lower))
    }
}

// MARK: - Header rows

extension PlaylistSummary {
    /// The header's label and value rows; a row with nothing to say is left out.
    func facts(locale: Locale = .current) -> [DetailFact] {
        var rows: [DetailFact] = []
        if let seed {
            rows.append(DetailFact(label: String(localized: "Seed", locale: locale), value: seed))
        }
        if duration >= 1 {
            let units: Set<Duration.UnitsFormatStyle.Unit> = duration >= 3600 ? [.hours, .minutes] : [.minutes, .seconds]
            let length = Duration.seconds(Int(duration))
                .formatted(.units(allowed: units, width: .abbreviated).locale(locale))
            rows.append(DetailFact(label: String(localized: "Length", locale: locale), value: length))
        }
        if !moods.isEmpty {
            rows.append(DetailFact(label: String(localized: "Mood", locale: locale), value: moods.joined(separator: ", ")))
        }
        if let bpm {
            rows.append(DetailFact(label: String(localized: "Average BPM", locale: locale), value: String(bpm)))
        }
        return rows
    }
}

/// One label and value row in a detail page's header.
nonisolated struct DetailFact: Equatable, Sendable, Identifiable {
    let label: String
    let value: String
    var id: String { label }
}
