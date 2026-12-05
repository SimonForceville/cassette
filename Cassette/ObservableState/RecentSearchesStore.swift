// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import Foundation
import Observation

/// The searches the user ran recently, newest first, per server. Kept on this device only.
///
/// A search counts once the user opens or plays a result, or leaves the query standing over its
/// results, so the list holds what was looked for, not every pause in typing.
@Observable
@MainActor
final class RecentSearchesStore {
    static let limit = 12
    nonisolated static let defaultsKey = "recentSearches.v1"

    private var queriesByServer: [String: [String]]
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        queriesByServer = (defaults.dictionary(forKey: Self.defaultsKey) as? [String: [String]]) ?? [:]
    }

    func queries(serverId: String) -> [String] {
        queriesByServer[serverId] ?? []
    }

    func record(_ query: String, serverId: String) {
        let cleaned = query.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard cleaned.count >= 2, !serverId.isEmpty else { return }
        var queries = queriesByServer[serverId] ?? []
        // Already the latest: nothing to write, and nothing for observers to redraw.
        guard queries.first != cleaned else { return }
        let key = Self.key(cleaned)
        queries.removeAll { Self.key($0) == key }
        // "nikki" then "nikki nair" is one search that was refined, not two.
        if let latest = queries.first, key.hasPrefix(Self.key(latest)) { queries.removeFirst() }
        queries.insert(cleaned, at: 0)
        if queries.count > Self.limit { queries.removeLast(queries.count - Self.limit) }
        queriesByServer[serverId] = queries
        persist()
    }

    func remove(_ query: String, serverId: String) {
        guard var queries = queriesByServer[serverId], let index = queries.firstIndex(of: query) else { return }
        queries.remove(at: index)
        queriesByServer[serverId] = queries.isEmpty ? nil : queries
        persist()
    }

    func clear(serverId: String) {
        guard queriesByServer[serverId] != nil else { return }
        queriesByServer[serverId] = nil
        persist()
    }

    private static func key(_ query: String) -> String {
        query.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    private func persist() {
        defaults.set(queriesByServer, forKey: Self.defaultsKey)
    }
}
