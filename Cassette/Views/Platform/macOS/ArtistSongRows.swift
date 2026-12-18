// Cassette — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.

#if os(macOS)
import SwiftData
import SwiftUI

/// The rows of the artist page's Songs table, with the library Songs table's columns.
///
/// Plain SwiftUI rows inside the artist page's `List`, below the hero, rather than the library's
/// native table (`SongTableView`): that table scrolls by itself, and an artist has hundreds of
/// songs at most. One `@Query` on `DownloadedTrack` and one on favourites drive every row's
/// downloaded and favourite state, as in the album and playlist views.
struct ArtistSongRows: View {
    let songs: [DisplayableSong]
    /// Aligned with `songs`; may briefly lag it, so rows past its end show blank cells.
    let columnValues: [SongColumnValues]
    let visibleColumns: [SongColumn]
    let downloadingIds: Set<String>
    let onTap: (Int) -> Void
    let onRate: (Int, Int) -> Void
    let onDownload: (String) -> Void
    let onRemoveDownload: (String) -> Void

    @Query private var downloadedTracks: [DownloadedTrack]
    @Query private var allFavorites: [FavoriteRecord]

    init(
        songs: [DisplayableSong],
        columnValues: [SongColumnValues],
        visibleColumns: [SongColumn],
        serverId: UUID,
        downloadingIds: Set<String>,
        onTap: @escaping (Int) -> Void,
        onRate: @escaping (Int, Int) -> Void,
        onDownload: @escaping (String) -> Void,
        onRemoveDownload: @escaping (String) -> Void
    ) {
        self.songs = songs
        self.columnValues = columnValues
        self.visibleColumns = visibleColumns
        self.downloadingIds = downloadingIds
        self.onTap = onTap
        self.onRate = onRate
        self.onDownload = onDownload
        self.onRemoveDownload = onRemoveDownload
        let sid = serverId
        _downloadedTracks = Query(filter: #Predicate<DownloadedTrack> { $0.serverId == sid })
    }

    var body: some View {
        // Built once per body evaluation rather than inside the row closure.
        let downloadedSongIds = Set(downloadedTracks.map(\.songId))
        let favoriteIds = Set(allFavorites.map(\.id))
        ForEach(songs.indices, id: \.self) { index in
            let song = songs[index]
            let liveDownloaded = downloadedSongIds.contains(song.id)
            let isDownloading = downloadingIds.contains(song.id)
            SongRow(
                song: song.withDownloaded(liveDownloaded),
                index: index + 1,
                isFavorite: favoriteIds.contains("song:\(song.id)"),
                columns: SongRowColumns(
                    visible: visibleColumns,
                    values: columnValues.indices.contains(index) ? columnValues[index] : .empty,
                    onRate: { onRate(index, $0) }
                ),
                onDownload: (liveDownloaded || isDownloading) ? nil : { onDownload(song.id) },
                onRemoveDownload: liveDownloaded ? { onRemoveDownload(song.id) } : nil,
                isDownloading: isDownloading
            )
            .selectableSongRowTaggedByForEach(index: index, song: song) { onTap(index) }
            .songSwipeActions(
                song: song.withDownloaded(liveDownloaded),
                onDownload: (liveDownloaded || isDownloading) ? nil : { onDownload(song.id) }
            )
        }
    }
}
#endif
