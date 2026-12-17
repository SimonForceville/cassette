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
| `POST /playlists/from-prompt` | `{ "prompt" }` (up to 500 characters) | `202 { "jobId", "state" }` |
| `GET /jobs/<id>` | | `Job` |
| `GET /jobs?kind=acquisition&active=1` | | `{ "jobs": [Job] }` |
| `POST /playlists/<playlistId>/keep` | | `204`: the playlist no longer expires |
| `POST /feedback/bad-match` | `{ "playlistId", "songId" }` | `204` |
| `POST /playlists/<playlistId>/suggestions` | `{ "limit", "exclude" }` | `{ "suggestions": [Suggestion], "message"? }` |
| `POST /feedback/added` | `{ "playlistId", "songId" }` | `204` |
| `GET /albums/<albumId>/completion` | | `{ "candidate": Candidate?, "tracks": [ReleaseTrack], "message"? }` |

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

**Playlist from a description** ("Playlist from a Description…" behind the + on the Playlists
screen): `prompt` is what the user typed ("soft morning jazz with female vocals"). It is one
request, not a conversation: the agent takes the most likely reading and never asks back. The job
is a playlist job like the one from a song; when it is `done`, `message` may carry one short line
about the result (what the list is, what the agent had to relax), which Cassette shows under
"Created <name>". When no playlist came out of it the job is `failed` and `message` says why;
Cassette shows it as is. An agent without this endpoint answers `404`.

**Keeping a playlist**: Cassette posts `/playlists/<id>/keep` for every playlist the user asked the
agent to build, and again when the user renames a playlist: a renamed playlist is one they took
over, so it must not expire. `404` (not one of the agent's playlists) is ignored.

**Playlist comment**: the agent may say which song a playlist was built from in the playlist's
comment on the music server, as one of its ` · ` separated parts: `like <artist> - <title>`.
Cassette shows that part as the playlist's seed and ignores the rest of the comment.

**Bad match**: Cassette removes the song from the playlist through the Subsonic API first,
then reports it, so the agent leaves it out when it rebuilds or extends that playlist.

**Suggestions** ("Suggest New Adds" on a playlist page): up to `limit` (Cassette asks for 5)
songs already in the library that would fit the playlist, best first. The agent leaves out
the playlist's own songs, the songs in `exclude` (the ones Cassette has already shown), and
songs reported as bad matches for that playlist. It answers within a few seconds, like any
other call. A **Suggestion** is `songId` (the server's song id) with optional `title`,
`artist` and `reason` (one short line on why it fits); Cassette reads the song itself from
the server. With nothing to suggest, `suggestions` is empty and `message` (otherwise `null`)
says why; Cassette shows it as is. That is also how the agent declines a playlist it rebuilds
from its own definition, where a song added by hand would not last: an empty list, and a message
saying where to change the playlist instead. `404` for a playlist the agent can't see.

The user listens first and then decides. **Add**: Cassette appends the song through the
Subsonic API, then posts `/feedback/added`, so the agent keeps the song when it rebuilds the
playlist. **Not for this playlist**: Cassette posts `/feedback/bad-match`, as for a removal,
and the agent stops suggesting that song, in any release, there. Songs the user does neither
with are only excluded for as long as the panel stays open. `/feedback/added` may be sent twice
for the same song; it answers `404` for a song it doesn't know.

**Complete an album** ("Complete Album" in an album page's toolbar): the user often has one or a
few songs of an album. `albumId` is the music server's album id. The agent looks up the album's
full release, choosing the one that holds the songs the library has of it, and answers within a
few seconds. `candidate` is an album Candidate as `/candidates` gives it: Cassette shows the
release and its tracks, and only when the user clicks "Download N Missing Songs" does it post the
candidate's id to `/acquisitions`. The agent then fetches the missing tracks only; the job's
`landed` / `total` count the whole release, with the tracks the library had as landed. A
**ReleaseTrack** is `position` (1-based, release order), `title`, `artist`?, `durationMs`? and
`availability` (`in_library`, `queued` or `new`, which means missing). With no release found,
`candidate` is `null` and `message` says why; Cassette shows it as is. `404` for an album the agent
doesn't know, or an agent without this endpoint.
