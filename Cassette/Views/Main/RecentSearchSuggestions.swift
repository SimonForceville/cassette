// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

import SwiftUI

/// The recent searches, offered under an empty search field. Picking one runs it again.
///
/// A view of its own so that only it redraws when a search is recorded: the views that own the
/// search field also own navigation, and must not observe the store themselves.
struct RecentSearchSuggestions: View {
    /// What is in the search field. Suggestions are only shown while it is empty; once the user
    /// types, the results are the answer and a menu over them would be in the way.
    let query: String

    @Environment(\.appContainer) private var container

    var body: some View {
        let serverId = container?.serverState.activeServer?.id.uuidString ?? ""
        let recent = container?.recentSearches.queries(serverId: serverId) ?? []
        if query.isEmpty, !recent.isEmpty {
            Section("Recent Searches") {
                ForEach(recent, id: \.self) { recentQuery in
                    Label(recentQuery, systemImage: "clock.arrow.circlepath")
                        .searchCompletion(recentQuery)
                }
            }
            Section {
                Button("Clear Recent Searches") {
                    container?.recentSearches.clear(serverId: serverId)
                }
            }
        }
    }
}
