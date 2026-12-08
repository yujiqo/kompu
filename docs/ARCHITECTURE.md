# Architecture

This file describes kompu as it is built: the database, the Rust backend (auth, sync, the JSON API) and the temporary frontend in `web/`.

## Overview

```
browser (web/*.html, *.js)
   │  fetch JSON, EventSource (SSE), cookie __Host-kompu_session
   ▼
backend (Rust, axum, one process on 127.0.0.1:3000)
   │  auth, Steam I/O, sync orchestration, validation, HTTP
   ├──────────────► Steam: OpenID, Web API, Store appdetails, GetItems
   │  sqlx: SELECT api_get_*(...), SELECT api_*(...), CALL api_*(...)
   ▼
PostgreSQL 17 (db/schema.sql, db/api/*.sql)
      invariants, state transitions, import rules, aggregations
```

There is one backend process and one database. Nothing is shared between processes, so in-memory state in the backend (sync locks and progress) is safe.

## The DB/backend split

The database owns everything about what data is valid and how it changes. The backend owns everything that talks to the outside world or holds short-lived state.

In the database:

- Constraints and the two triggers on `library_entries`: milestone dates (`beaten_at`, `completed_at`) and the rule that `completed` requires every achievement unlocked.
- `api_sync_game_achievements`: an atomic diff of one game's achievement snapshot for one user. It promotes a fully unlocked game to `completed`, demotes a no-longer-complete game to `beaten`, and achieves active `complete` goals.
- `api_import_owned_game`: the library import. A new entry starts as `backlog` when playtime is 0 and `playing` otherwise. An existing entry only gets its playtime and last-played time updated, its status is never touched by import.
- Goal transitions (`api_complete_goal`, `api_drop_goal`) and manual status changes (`api_set_library_status`).
- Sessions: creation, lookup with idle and absolute expiry, revocation.
- Read views and every dashboard aggregation.

Ownership is enforced inside each routine with `WHERE ... AND user_id = p_user_id`. When nothing matches, the routine raises `P0002`, which the backend turns into a 404. A user can't tell whether another user's object exists.

In the backend:

- Steam OpenID login, session cookies, the `AuthUser` extractor, the `Origin` check and security headers.
- All Steam HTTP calls, parsing Steam's formats (release date strings, platform flags, minutes to hours, Unix times).
- Sync orchestration: deciding which games need an achievement refresh, the per-user lock, the progress channel behind SSE, and the rate-limited metadata worker.
- Request validation for friendly 422 errors. DB constraints stay as the backstop.
- Mapping SQLSTATE codes to HTTP statuses and building image URLs from `steam_app_id`.

The backend writes only through `api_*` routines and reads only through `api_get_*` functions or `vw_*` views.

## Database

See [DATABASE.md](DATABASE.md) for every table, view and routine. Tables: `users`, `sessions`, `games`, `genres`, `platforms`, `game_genres`, `game_platforms`, `library_entries`, `achievements`, `user_achievements`, `notes`, `goals`.

There are no migration files yet. Changes are edits to `schema.sql` and the files in `db/api/` followed by `./db/reset.sh`, which drops all data. `db/test.sql` runs in a transaction and rolls back.

## Backend

The crate lives in `backend/` and is named `kompu`. Files: `main.rs`, `config.rs`, `error.rs`, `auth.rs`, `steam.rs`, `sync.rs`, `routes/` with `health`, `auth`, `me`, `sessions`, `sync`, `library`, `notes`, `goals` and `dashboard`, and `db/` with `users`, `sessions`, `sync`, `library`, `notes`, `goals` and `dashboard`.

| File | Responsibility |
| --- | --- |
| `main.rs` | Load config, open the pool, start the metadata worker, build the router, serve `web/` as static files, bind. |
| `config.rs` | Read `.env` into a `Config` (`DATABASE_URL`, `STEAM_API_KEY`, `PUBLIC_URL`, `BIND_ADDR`, optional `WEB_DIR`). |
| `error.rs` | `AppError` and its `IntoResponse`: SQLSTATE to HTTP mapping, JSON error body. |
| `auth.rs` | OpenID redirect and verification, token generation and hashing, cookies, `AuthUser` extractor, `Origin` check middleware. |
| `steam.rs` | The only code that calls Steam. Typed responses for `GetPlayerSummaries`, `GetOwnedGames`, `GetSchemaForGame`, `GetPlayerAchievements`, `appdetails`, `GetItems`. |
| `sync.rs` | `SyncHub`: per-user lock and `tokio::sync::broadcast` progress channel, the sync task, the metadata worker queue. |
| `db/*.rs` | One async function per `api_*` routine, grouped by area, plus `health` in `db/mod.rs`. The only files with SQL strings. |
| `routes/*.rs` | `health`, `auth`, `me`, `sessions`, `sync`, `library`, `notes`, `goals`, `dashboard`. Thin handlers. |

Shared state is an `AppState { pool: PgPool, config: Arc<Config>, http: reqwest::Client, sync: SyncHub }` passed with axum's `State`. `http` has a 15 second timeout and the user agent `kompu/0.1`.

At startup the backend calls `dotenvy::dotenv()`, which also searches parent directories, so `cargo run` in `backend/` finds the `.env` at the repository root. A missing required variable, an unreachable database (5 second acquire timeout) or a bind error stops the process with a one-line message and exit code 1. `PUBLIC_URL` is stored without a trailing slash. `Config` has a hand-written `Debug` that hides `DATABASE_URL` and `STEAM_API_KEY`. `WEB_DIR` defaults to `../web`, relative to the working directory. The pool has at most 10 connections. Ctrl-C shuts the server down gracefully. `TraceLayer` logs one line per request at the `info` level, so `RUST_LOG=kompu=info,tower_http=info` shows them.

Every response, including static files and 404s, gets the three security headers listed under [Auth](#auth) from `SetResponseHeaderLayer::overriding` in `main.rs`.

Queries use sqlx at runtime (`sqlx::query_as::<_, T>(...)`), not the compile-time macros, so building doesn't need a live database. `NUMERIC` columns map to `rust_decimal::Decimal` (serialized as JSON numbers), `TIMESTAMPTZ` to `chrono::DateTime<Utc>`, `TEXT[]` to `Vec<String>`.

### Errors

| SQLSTATE | Meaning | HTTP |
| --- | --- | --- |
| `P0002` | not found, or not yours | 404 |
| `22023`, `23514`, `23502`, `22P02`, `23503` | invalid input or constraint | 422 |
| `23505` | duplicate | 409 |
| anything else | | 500 |

Backend-only errors: no or expired session is 401, bad `Origin` is 403, a sync already running is 409, a Steam failure is 502. A failed input check in a handler (unknown status or goal type, a note or title that is blank or too long) is 422, and so is a JSON body that doesn't parse or misses a field (`From<JsonRejection>` in `error.rs`). The body is always `{"error": {"code": "not_found", "message": "..."}}`. For 500 the message is generic and the details go to the log. For a DB error mapped to 404, 409 or 422 the message is the DB's exception message, for example `Library entry 5 not found`. The mapping is `status_for_sqlstate` in `error.rs`.

## Auth

Login uses Steam OpenID 2.0. kompu never sees a Steam password or Steam session, only the user's 64-bit Steam ID, so a stolen kompu session can't touch the Steam account.

1. `GET /auth/steam` generates a random `state`, sets `__Host-kompu_login=<state>` (HttpOnly, Secure, SameSite=Lax, Path=/, Max-Age=600) and redirects to `https://steamcommunity.com/openid/login` with `openid.return_to=<PUBLIC_URL>/auth/steam/callback?state=<state>` and `openid.realm=<PUBLIC_URL>`.
2. `GET /auth/steam/callback` checks that the `state` query value equals the login cookie and clears the cookie on every outcome. This stops an attacker from logging a victim into the attacker's account.
3. It checks `openid.mode` is `id_res`, `openid.op_endpoint` is `https://steamcommunity.com/openid/login`, `openid.return_to` is exactly `<PUBLIC_URL>/auth/steam/callback?state=<state>` with the same `state`, `openid.claimed_id` is `https://steamcommunity.com/openid/id/` followed by exactly 17 digits, and `openid.signed` lists `op_endpoint`, `claimed_id`, `return_to` and `response_nonce`. The exact `return_to` binds Steam's signed answer to the login cookie, so a leaked callback URL can't be replayed with another browser's login cookie. `check_authentication` only vouches for the signed fields, hence the `openid.signed` check.
4. It POSTs every `openid.*` parameter back to Steam with `openid.mode=check_authentication` and requires `is_valid:true` in the response.
5. It fetches the profile with `GetPlayerSummaries`, calls `api_upsert_user`, creates a new session and redirects to `/sync.html` when the user has never synced, otherwise to `/library.html`.

All redirects are 303 (axum's `Redirect::to`). Any failure in steps 2 to 5 logs the reason and redirects to `/?error=login`, so the user never learns which check failed. The checks live in `auth::verify_openid`.

Sessions are server-side. The cookie holds 32 random bytes from the OS RNG (`rand::rngs::SysRng`, which is what rand 0.10 calls `OsRng`), base64url encoded without padding. The DB stores only the SHA-256 of the token in `sessions.token_hash`, so a leaked database can't be used to log in. A session expires after 7 days without use or 30 days after creation, whichever comes first. Every login creates a new session. Logout deletes the row; "log out everywhere" deletes all of the user's rows.

The cookie is `__Host-kompu_session` with `HttpOnly; Secure; SameSite=Lax; Path=/` and no `Domain`. `HttpOnly` keeps it away from JavaScript, `__Host-` and `Secure` pin it to our exact host over HTTPS, `Lax` keeps it off cross-site POSTs. Chrome and Firefox treat `http://localhost` as secure, so this works locally. Safari does not, so use Chrome or Firefox.

Every request with a method other than GET, HEAD or OPTIONS must carry an `Origin` header equal to the origin of `PUBLIC_URL` (scheme, host and port), or it gets a 403. This is `auth::require_same_origin`, applied to the whole router with `middleware::from_fn_with_state`.

`AuthUser` is an extractor: a handler that takes it gets a 401 unless the session cookie hashes to a live row in `api_get_session_user`. Each lookup also bumps `last_seen_at`.

Every response carries:

```
Content-Security-Policy: default-src 'self'; script-src 'self'; style-src 'self'; img-src 'self' https://*.steamstatic.com; connect-src 'self'; object-src 'none'; base-uri 'none'; frame-ancestors 'none'
X-Content-Type-Options: nosniff
Referrer-Policy: same-origin
```

## Sync

Steam has no change feed, so sync compares what Steam reports with what we stored. The code is `sync.rs`, the Steam calls are in `steam.rs`.

A sync run for one user (`sync::spawn_run`, then `run_sync` in a background task):

1. Take the user's lock in `SyncHub`. If a run is already active, `POST /api/sync` returns 409 and the client just listens to events.
2. Read `users.steam_synced_at` as the previous sync time.
3. Library phase: one `GetOwnedGames` call with `include_appinfo=1` and `include_played_free_games=1`. For each game, call `api_import_owned_game` with the title, hours and `rtime_last_played` (null when it is 0). Hours are `playtime_forever / 60` unrounded, the DB rounds them to one decimal, so a game played for 1 minute starts as `playing`. A game without a name gets the title `App <appid>`. A response without `game_count` means the profile or game details are private, and the run fails with a message telling the user to make game details public.
   Then image paths (`sync::refresh_assets`): for the games from `api_get_games_missing_assets`, call `IStoreBrowseService/GetItems` with up to 50 app IDs per request and store the paths with `api_set_game_assets`. A failure here is only logged and doesn't fail the run. No progress event is sent for it.
4. Achievements phase: refresh achievements where `sync::needs_achievement_refresh` says so. With a previous sync time, that is an entry that is new with playtime above 0, or whose `rtime_last_played` is later than the previous sync time. Without one (the first run, or any run after a failed first run), it is every game with playtime above 0. For each game, fetch `GetSchemaForGame`, and `GetPlayerAchievements` only when the schema has achievements, merge them into the snapshot JSON (`sync::merge_achievements`) and `CALL api_sync_game_achievements`. Up to 8 games run concurrently (`buffer_unordered(8)`). A game without stats is synced with an empty snapshot.
5. If every game succeeded, call `api_mark_user_synced`. If any game failed for a reason other than "no stats", the previous sync time stays, so the next run retries those games. The failures are logged and the run still ends with `done`, where `achievements_refreshed` counts only the games that succeeded.
6. Queue the user for the metadata worker, release the lock and then send `done`. A failure in step 1 to 5 sends `failed` with a message instead. The lock is released before the last event, so a client that reacts to `done` with a new `POST /api/sync` doesn't get a 409.

The run itself is a second `tokio::spawn` inside the first one. A panic in it becomes a `JoinError`, so the lock is released and `failed` is sent in every case. `failed` carries the message of the `AppError`, except for internal errors, which become "Sync failed, try again later" with the details in the log.

`SyncHub` holds, behind one `std::sync::Mutex`, a `broadcast` channel (capacity 64) per user and the set of users with a running run. A channel is created on the first `subscribe` or event and never removed. Progress goes into the channel as `{phase, done, total}`, at the start of each phase, every 10 games and at the end of each phase. `GET /api/sync/events` subscribes first, then reads the running flag for the `state` event, so no event is lost between the two. A client that falls behind skips the progress events it missed. Progress lives only in memory. If the backend restarts mid-run, the next run picks up the same work because `steam_synced_at` wasn't updated.

Runs start in three ways: the first login (the `/sync.html` page calls `POST /api/sync`), the "Sync now" button, and `GET /api/me` when `steam_synced_at` is null or more than an hour old (the backend starts a run in the background and the page shows a small "syncing" label). While a user has never synced successfully, every `GET /api/me` without an active run starts a new one.

Game metadata (developer, genres, platforms, release date) comes from the Store `appdetails` endpoint, which allows about 200 requests per 5 minutes per IP. One metadata worker task (`sync::metadata_worker`) runs for the whole process and reads user IDs from an unbounded `mpsc` queue. Each run that got past the library phase queues its user. The worker reads `api_get_games_missing_metadata` and fetches the games one at a time, waiting 1.5 seconds before each request, then calls `api_upsert_game` with the title from our DB, which sets `games.metadata_synced_at`. On HTTP 429 it waits 60 seconds and retries the same game. A game Steam reports as `success: false` is stored with its title only, so it counts as synced and isn't retried forever. The worker remembers every app ID it has tried in this process, including failed ones, and skips them later, so a broken app isn't retried on every sync until the backend restarts. Several developers are joined with `, `. Release dates are parsed with the formats `%d %b, %Y` and `%b %d, %Y`; anything else (`Q3 2025`, `Coming soon`) is stored only in `release_date_raw`. Platforms map `windows`, `mac` and `linux` to `Windows`, `macOS` and `Linux`. The dashboard shows `api_get_metadata_progress` until everything is loaded.

Steam errors are a `steam::SteamError`: `PrivateLibrary`, `NoStats` (HTTP 400 with "no stats" from `GetPlayerAchievements`), `RateLimited` (HTTP 429) and `Failed`. Every Web API error is built from `err.without_url()`, because the URL contains the API key.

The parsers are tested with JSON fixtures in `backend/fixtures/steam/`. They were written by hand after Steam's response shapes, not saved from real responses, except `store_items.json`, which is a shortened real `GetItems` response.

Images are not stored, only their paths. Older apps keep their images at `https://shared.cloudflare.steamstatic.com/store_item_assets/steam/apps/<appid>/library_600x900.jpg` and `header.jpg`, but newer apps keep each image in its own hash folder, like `.../apps/5482350/b3ba9ff7.../library_capsule.jpg`, which can't be built from the app ID. `IStoreBrowseService/GetItems` (with `data_request.include_assets`, no API key needed, not officially documented) returns for each app an `asset_url_format` like `steam/apps/620/${FILENAME}?t=1790187113` and file names for `library_capsule` and `header`. `steam::get_store_assets` fills the format and sync stores the results in `games.poster_path` and `header_path`. The backend builds `poster_url` and `poster_fallback_url` from these paths, and from the old pattern while a path is null (`routes/library.rs`). An unknown app comes back with `success: 15` and no assets, so it is skipped and asked again on the next run. Achievement icon URLs come from `GetSchemaForGame` and are stored in `achievements.icon_url` and `icon_gray_url`. The schema still returns them on `https://steamcdn-a.akamaihd.net/steamcommunity/public/images/apps/`, where newer games answer 404 with an HTML page (Firefox then blocks it with OpaqueResponseBlocking). `steam::parse_schema` rewrites that prefix to `https://shared.fastly.steamstatic.com/community_assets/images/apps/`, which serves the same files for old and new games.

## Frontend

`web/` is temporary. Plain HTML pages, one JS file per page and shared `api.js` and `nav.js`. There is no CSS, the pages use browser default styles, and image sizes come from `width` and `height` attributes. Table header cells get `align="left"`, because browsers center `<th>` by default. No build step, no frameworks, no CDN. The backend serves the folder as static files.

Pages: `index.html` (login), `sync.html` (first-sync progress), `library.html`, `game.html?entry=<id>`, `goals.html`, `dashboard.html` and `sessions.html`.

- `api.js` defines the global `kompu.api(path, {method, body})`. It calls `fetch` with `credentials: "same-origin"` and JSON headers and returns the parsed JSON, or `null` for 204. On 401 it goes to `/` with `location.replace`. On another error it throws an `Error` with the server's `error.message` and the HTTP code in `err.status`. The browser adds the `Origin` header to POST, PATCH and DELETE by itself. It also defines the shared helpers: `kompu.statuses` (the five library statuses in order), `kompu.when(value)` (a timestamp in the browser's locale), `kompu.loadPoster(img, entry, onFail)` for the poster fallback described below, and `kompu.goalActions(goal, onDone)`, which returns the Complete and Drop buttons of an active goal with a place for their error.
- `nav.js` fills `<header id="nav">` on every logged-in page: links (the current page as `<strong>`) and a GitHub icon (`github.svg`), avatar and name from one `GET /api/me` per page load, a "Sync now" button (`POST /api/sync`, 409 ignored), a "syncing" label in `<strong>` driven by an `EventSource` on `/api/sync/events`, and "Log out" (`POST /auth/logout`, then `/`). A `failed` event or a failed request shows its message in that label instead. After `done` it fires a `kompu:synced` event on `document`, and the library, game, goals and dashboard pages reload their data on it. When the page comes back from the back-forward cache it reloads, so after logout the back button gets a 401 from the API instead of showing old data.
- `index.js` uses plain `fetch` for `/api/me`, because `kompu.api` would redirect a 401 back to the same page. A logged-in user goes to `/library.html`, or to `/sync.html` if they never synced. Otherwise the login box shows, with an error line when the URL has `?error=login`.
- `sync.js` opens the `EventSource` first and sends `POST /api/sync` when the first `state` event says no run is active. It shows the phase, `done / total` and a `<progress>` bar, goes to `/library.html` on `done`, and shows the message and a "Try again" button (a page reload) on `failed` or when the stream closes for good, for example on 401.
- `library.js` reads `?status=` (an unknown value means all) and renders the six tabs (the current one as `<strong>`) and a `<table role="presentation">` used as a grid with 6 games per row. Each cell is only a 200x300 poster linking to `/game.html?entry=<entry_id>`, with the game title as its `alt` and tooltip. A poster that fails to load is replaced by `poster_fallback_url` (without the `height` attribute, so the 460x215 image keeps its ratio), and when that fails too, or there is no poster, the link shows the title as text.
- `game.js` reads `?entry=`. A 404 or 400 from `GET /api/library/<id>` (or no `entry` at all) shows "Game not found" with a link to the library. Otherwise it shows a 200x300 poster (same fallback as the library, hidden when both fail), title, developer, release date (`release_date`, else `release_date_raw`), genres, platforms, hours and last played. The status `<select>` sends `PATCH` and keeps the old value until the server answers, so an error (like completing with locked achievements) shows next to it and the select doesn't move. Goals: a form with type and title, where the required title input is shown only for `custom` (for `beat` and `complete` it is hidden and disabled and the title is sent as null), and a list with Complete and Drop buttons on active goals. After a goal action the entry is read again, because completing a `beat` or `complete` goal changes the status. Notes: a textarea to add one, the list newest first with created and edited times, line breaks kept with `<br>`, Edit replaces the text with a textarea in place, and Delete asks "Delete this note?" with Yes and No buttons in the page. Achievements: unlocked count and percent, then a list (unlocked first, newest unlock on top) with a 64x64 icon (`icon_url` when unlocked, `icon_gray_url` when locked), name, description and unlock date. A hidden locked achievement shows only "Hidden achievement". The page reloads entry, goals and achievements on `kompu:synced`.
- `goals.js` loads `GET /api/goals` once and splits it into Active, Achieved and Dropped lists. Each goal shows the game title linking to its game page, type and title, the achieved date, and for `complete` goals a `<progress>` with unlocked/total and percent. Active goals have Complete and Drop buttons, and the server's error shows next to them.
- `dashboard.js` renders `GET /api/dashboard` as tables: totals (games, hours, achievements), games by status with a `<meter>` against `games_total`, the top 10 genres by hours with a `<meter>` against the top genre, and goals achieved per month with a `<meter>` against the best month. While `games_with_metadata < games_total` a line says genre data is still loading (x of y games).
- `sessions.js` lists `GET /api/sessions` with "This device" on the current one, user agent, login and last seen times, and a "Log out" button per session (`DELETE /api/sessions/<id>`). "Log out everywhere" sends `DELETE /api/sessions`. Logging out the current session or everywhere goes to `/`. A browser whose session was removed gets 401 on its next request and goes to `/` through `api.js`.

Because of the CSP, scripts are loaded with `<script src="..." defer>`, there are no inline scripts or `on*` attributes, and anything dynamic is set from JS (`hidden`, `progress.value`). User text (game titles, display names, error messages) is always rendered with `textContent` or `document.createElement`, never `innerHTML`.
