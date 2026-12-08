# API

Every endpoint of the backend, the DB routine it calls, its input and its output. Paths under `/api` return JSON. Paths under `/auth` redirect. Static files from `web/` are served for everything else.

Status: every endpoint below is built (health in step 3, auth and sessions in step 4, sync in step 5, library, notes, goals and dashboard in step 6). A change to an endpoint updates its entry here.

## Conventions

- Auth: every `/api` endpoint except `/api/health` needs a valid `__Host-kompu_session` cookie, otherwise 401. `user_id` always comes from the session, never from the path, query or body.
- Requests that change data (POST, PATCH, DELETE) need `Origin` equal to `PUBLIC_URL`, otherwise 403.
- Bodies are JSON with `Content-Type: application/json`.
- Times are RFC 3339 strings in UTC. Hours and percents are JSON numbers.
- Errors: `{"error": {"code": "<code>", "message": "<text>"}}` where code is one of `unauthorized`, `forbidden`, `not_found`, `invalid`, `conflict`, `steam_unavailable`, `internal`. See the error table in [ARCHITECTURE.md](ARCHITECTURE.md#errors).
- `poster_url` and `poster_fallback_url` in responses are built by the backend from the image paths sync stored, or from `steam_app_id` when there are none yet. See [ARCHITECTURE.md](ARCHITECTURE.md#sync).

Shared shapes:

```
LibraryEntry {
  entry_id, game_id, steam_app_id|null, game_title, developer|null,
  release_date|null, release_date_raw|null, genres: [string], platforms: [string],
  status, hours_played, last_played_at|null, created_at, beaten_at|null, completed_at|null,
  poster_url|null, poster_fallback_url|null
}

Goal {
  goal_id, entry_id|null, game_id, steam_app_id|null, game_title, goal_type, title|null, status,
  created_at, achieved_at|null, library_status|null, hours_played|null,
  achievements_total, achievements_unlocked, achievement_percent
}

Note { id, entry_id, notes, created_at, updated_at|null }
```

`release_date` is a `YYYY-MM-DD` string. `steam_app_id`, and with it the poster URLs, is null only for games that didn't come from Steam, which the app doesn't create. In a `Goal`, `entry_id`, `library_status` and `hours_played` are null only if the library entry is gone. The `|null` marks match the nullable columns, so a client should handle them.

Every endpoint with `{entry_id}` in the path returns 404 when the entry isn't the user's, also the list endpoints. The handler reads the entry with `api_get_entry` next to the list, because the list routines return an empty list in that case.

## Health

| Method and path | DB | Input | Output |
| --- | --- | --- | --- |
| `GET /api/health` | `SELECT 1` | none | `{"ok": true}` |

## Auth and sessions

| Method and path | DB | Input | Output |
| --- | --- | --- | --- |
| `GET /auth/steam` | none | none | 303 to Steam, sets `__Host-kompu_login` |
| `GET /auth/steam/callback` | `api_upsert_user`, `api_create_session`, `api_get_user` | Steam's `openid.*` query, `state` | 303 to `/sync.html` (never synced) or `/library.html`, sets `__Host-kompu_session` and always clears `__Host-kompu_login`. On failure 303 to `/?error=login` |
| `POST /auth/logout` | `api_delete_session(user_id, session_id)` | none | 204, clears the cookie |
| `GET /api/me` | `api_get_user(user_id)` | none | `{id, display_name, avatar_url, steam_id, created_at, steam_synced_at, syncing: bool}`. Starts a background sync when `steam_synced_at` is null or older than an hour and no run is active |
| `GET /api/sessions` | `api_get_sessions(user_id, session_id)` | none | `[{id, user_agent, created_at, last_seen_at, expires_at, is_current}]` |
| `DELETE /api/sessions/{id}` | `api_delete_session(user_id, id)` | none | 204. Clears the cookie when `id` is the current session |
| `DELETE /api/sessions` | `api_delete_user_sessions(user_id)` | none | 204, clears the cookie |

The `AuthUser` extractor calls `api_get_session_user(token_hash)` on every request. It returns `{session_id, user_id}` or no row.

## Sync

| Method and path | DB | Input | Output |
| --- | --- | --- | --- |
| `POST /api/sync` | see sync in ARCHITECTURE.md | none | 202 `{"started": true}`, or 409 when a run is active |
| `GET /api/sync/events` | none | none | `text/event-stream` |

SSE events:

```
event: state      data: {"running": bool}                          sent first, on connect
event: progress   data: {"phase": "library"|"achievements", "done": n, "total": n}
event: done       data: {"games": n, "achievements_refreshed": n}
event: failed     data: {"message": "..."}
```

The stream stays open with keep-alive comments. When no run is active it sends `state` with `running: false` and keeps waiting for the next run.

`progress` comes at the start of each phase (`done: 0`), every 10 games and at the end of each phase. A client that falls behind skips the events it missed. `done` also comes when some achievement refreshes failed: `achievements_refreshed` counts only the games that succeeded, and `steam_synced_at` isn't updated, so the next run retries them. `failed.message` is meant for the user, for example the private game details message or "Sync failed, try again later".

## Library

| Method and path | DB | Input | Output |
| --- | --- | --- | --- |
| `GET /api/library` | `api_get_library(user_id, status)` | query `status` (optional, one of the five statuses) | `[LibraryEntry]`, playing first, then backlog, beaten, completed, dropped |
| `GET /api/library/{entry_id}` | `api_get_entry(user_id, entry_id)` | none | `LibraryEntry` |
| `PATCH /api/library/{entry_id}` | `api_set_library_status(user_id, entry_id, status)` | `{"status": "beaten"}`, one of the five statuses | `LibraryEntry` (re-read with `api_get_entry`) |
| `GET /api/library/{entry_id}/achievements` | `api_get_achievements(user_id, entry_id)` | none | `[{achievement_id, api_name, name|null, description|null, hidden, icon_url|null, icon_gray_url|null, unlocked, unlocked_at|null}]` |

Setting `completed` by hand fails with 422 unless every achievement is unlocked.

## Notes

| Method and path | DB | Input | Output |
| --- | --- | --- | --- |
| `GET /api/library/{entry_id}/notes` | `api_get_play_sessions(user_id, entry_id)` | none | `[Note]`, newest first |
| `POST /api/library/{entry_id}/notes` | `api_add_play_session(user_id, entry_id, notes)`, `api_get_play_session(user_id, id)` | `{"notes": "..."}`, 1 to 10000 characters after trimming | 201 `Note` |
| `PATCH /api/notes/{id}` | `api_update_play_session(user_id, id, notes)`, `api_get_play_session(user_id, id)` | `{"notes": "..."}` | `Note` |
| `DELETE /api/notes/{id}` | `api_delete_play_session(user_id, id)` | none | 204 |

## Goals

| Method and path | DB | Input | Output |
| --- | --- | --- | --- |
| `GET /api/goals` | `api_get_goals(user_id, NULL)` | query `status` (optional: `active`, `achieved`, `dropped`), filtered in the handler | `[Goal]`, newest first |
| `GET /api/library/{entry_id}/goals` | `api_get_goals(user_id, entry_id)` | none | `[Goal]` |
| `POST /api/library/{entry_id}/goals` | `api_create_goal(user_id, entry_id, goal_type, title)` | `{"goal_type": "beat"|"complete"|"custom", "title": "..."|null}`. `title` is required for `custom`, at most 200 characters | 201 `Goal` |
| `POST /api/goals/{id}/complete` | `api_complete_goal(user_id, id)` | none | `Goal` |
| `POST /api/goals/{id}/drop` | `api_drop_goal(user_id, id)` | none | `Goal` |

Completing a `beat` goal sets the entry to `beaten` unless it is already `completed`. Completing a `complete` goal sets `completed` and fails with 422 unless every achievement is unlocked. A `custom` goal doesn't change the entry. A `complete` goal is also achieved automatically by sync when the game reaches 100%.

Create, complete and drop return the goal re-read with `api_get_goals`. A `title` on a `beat` or `complete` goal is stored too, with the same 200 character limit; a blank title is stored as null. Completing a goal that isn't active is 422, dropping one is 404 (`Active goal 5 not found`). Several goals of the same type on one game are allowed.

## Dashboard

| Method and path | DB | Input | Output |
| --- | --- | --- | --- |
| `GET /api/dashboard` | `api_get_dashboard`, `api_get_hours_by_genre`, `api_get_goals_achieved_by_month`, `api_get_metadata_progress`, all with `user_id` | none | see below |

```
{
  "totals": {games_total, games_backlog, games_playing, games_beaten, games_completed,
             games_dropped, hours_total, achievements_total, achievements_unlocked,
             achievement_percent},
  "hours_by_genre": [{genre_name, games_in_genre, total_hours}],
  "goals_by_month": [{month: "2026-12", achieved: n}],
  "metadata": {games_total, games_with_metadata}
}
```

`achievements_total` only counts games whose achievements have been fetched, which is every game with playtime above 0.
