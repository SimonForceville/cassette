# Library agent API

Cassette can talk to a self-hosted *library agent*: an assistant that adds music to the
Subsonic server's library and builds playlists on it. The user enters its address and token
in Settings › Integrations › Library Agent; Cassette keeps them in the Keychain. Nothing in
Cassette calls the agent until it is set up.

All paths are under `/api/v1`. Every request, `/health` included, carries
`Authorization: Bearer <token>`. Bodies are JSON.

## Errors

`{ "error": { "code": "...", "message": "..." } }` with `401` for a bad or missing token,
`404` for an unknown job, playlist or candidate (candidate ids expire), `409` when adding
something already in the library, and `503` while the music server is unreachable
(`unavailable`) or its disk is full (`disk_full`).

## Endpoints

| Method and path | Body | Answer |
|---|---|---|
| `GET /health` | | `{ "ok": true, "version": "..." }` |
| `GET /candidates?q=<text>&limit=3` | | `{ "candidates": [Candidate] }`: up to `limit` tracks, then up to `limit` albums |
| `POST /acquisitions` | `{ "candidateId" }` | `202 { "jobId", "state" }`; the same candidate twice gives the same job |
| `POST /playlists/from-song` | `{ "songId", "size"? }` (1–100) | `202 { "jobId", "state" }` |
| `GET /jobs/<id>` | | `Job` |
| `GET /jobs?kind=acquisition&active=1` | | `{ "jobs": [Job] }` |
| `POST /playlists/<playlistId>/keep` | | `204`: the playlist no longer expires |
| `POST /feedback/bad-match` | `{ "playlistId", "songId" }` | `204` |

**Candidate**: `id` (opaque, valid for an hour), `kind` (`track` or `album`), `title`,
`artist`, `source`, `availability` (`new`, `queued` or `in_library`); tracks may add `album`,
`coverUrl`, `durationMs`; albums may add `year`, `coverUrl`, `trackCount`, `recordType`
(`album`, `ep`, `single`, `compile`); `in_library` rows add the server's `navidromeAlbumId` /
`navidromeSongIds`.

**Job**: `id`, `kind` (`acquisition` or `playlist`), `state` (`queued`, `running`,
`downloading`, `importing`, `done`, `partial`, `failed`; clients treat unknown states as still
working), `message`?; acquisitions add `landed` / `total`
and, once the server has the songs, `navidromeAlbumId` / `navidromeSongIds`; playlist jobs
add `playlistId` and `name` when done. An acquisition can stay `queued` for hours.

**Playlist comment**: the agent may say which song a playlist was built from in the playlist's
comment on the music server, as one of its ` · ` separated parts: `like <artist> - <title>`.
Cassette shows that part as the playlist's seed and ignores the rest of the comment.

**Bad match**: Cassette removes the song from the playlist through the Subsonic API first,
then reports it, so the agent leaves it out when it rebuilds or extends that playlist.
