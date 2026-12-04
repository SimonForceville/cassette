# Library agent API

Cassette can talk to a self-hosted *library agent*: an assistant that adds music to the
Subsonic server's library and builds playlists on it. The user enters its address and token
in Settings › Integrations › Library Agent; Cassette keeps them in the Keychain. Nothing in
Cassette calls the agent until it is set up.

All paths are under `/api/v1`. Requests carry `Authorization: Bearer <token>`. Bodies are JSON.

## Errors

`{ "error": { "code": "...", "message": "..." } }` with `401` for a bad or missing token,
`404` for an unknown job or candidate, `503` while the music server is unreachable.

## Endpoints

| Method and path | Body | Answer |
|---|---|---|
| `GET /health` | | `{ "ok": true, "version": "..." }` |
| `GET /candidates?q=<text>&limit=3` | | `{ "candidates": [Candidate] }`, at most 3 |
| `POST /acquisitions` | `{ "candidateId" }` | `202 { "jobId" }` |
| `POST /playlists/from-song` | `{ "songId", "size"? }` | `202 { "jobId" }` |
| `GET /jobs/<id>` | | `Job` |
| `GET /jobs?kind=acquisition&active=1` | | `{ "jobs": [Job] }` |
| `POST /playlists/<playlistId>/keep` | | `204`: the playlist no longer expires |
| `POST /feedback/bad-match` | `{ "playlistId", "songId" }` | `204` |

**Candidate**: `id` (opaque, valid for an hour), `kind` (`track` or `album`), `title`,
`artist`, `album`?, `year`?, `coverUrl`?, `source`?, `availability` (`new`, `queued` or
`in_library`), and for `in_library` the server's `navidromeAlbumId` / `navidromeSongIds`.

**Job**: `id`, `kind` (`acquisition` or `playlist`), `state` (`queued`, `downloading`,
`importing`, `done`, `partial`, `failed`), `message`?; acquisitions add `landed` / `total`
and, once the server has the songs, `navidromeAlbumId` / `navidromeSongIds`; playlist jobs
add `playlistId` and `name` when done. An acquisition can stay `queued` for hours.

**Bad match**: Cassette removes the song from the playlist through the Subsonic API first,
then reports it, so the agent leaves it out when it rebuilds or extends that playlist.
