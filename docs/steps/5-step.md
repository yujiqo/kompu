# Step 5: Steam client and sync

## Goal

A logged-in user's library, playtime and achievements are imported from Steam and kept up to date. Progress streams over SSE. Game metadata loads in the background at Steam's rate limit.

## Read first

- `AGENTS.md`
- `docs/ARCHITECTURE.md`, section "Sync", completely
- `docs/API.md`, "Sync" and `GET /api/me`
- The handoffs of steps 2 and 4, `backend/src/steam.rs`, `backend/src/db.rs`, and in `db/api.sql`: `api_import_owned_game`, `api_sync_game_achievements`, `api_mark_user_synced`, `api_get_games_missing_metadata`, `api_upsert_game`

## Context

Steam endpoints used here. All Web API calls take `key=<STEAM_API_KEY>`.

- `GET https://api.steampowered.com/IPlayerService/GetOwnedGames/v1/?steamid=<id>&include_appinfo=1&include_played_free_games=1` returns `{"response": {"game_count": n, "games": [{"appid", "name", "playtime_forever", "rtime_last_played", ...}]}}`. `playtime_forever` is minutes. `rtime_last_played` is Unix seconds, 0 for never. A private profile or private game details return `{"response": {}}`.
- `GET https://api.steampowered.com/ISteamUserStats/GetSchemaForGame/v2/?appid=<appid>&l=english` returns `{"game": {"availableGameStats": {"achievements": [{"name", "displayName", "description", "hidden", "icon", "icongray"}]}}}`. Games without achievements return `{"game": {}}` or no `availableGameStats`. `hidden` is 0 or 1, and hidden achievements often have no `description`.
- `GET https://api.steampowered.com/ISteamUserStats/GetPlayerAchievements/v1/?steamid=<id>&appid=<appid>` returns `{"playerstats": {"success": true, "achievements": [{"apiname", "achieved", "unlocktime"}]}}`. Games without stats answer HTTP 400 with `"Requested app has no stats"`; treat that as no achievements, not as a failure.
- `GET https://store.steampowered.com/api/appdetails?appids=<appid>&l=english` returns `{"<appid>": {"success": true, "data": {"developers": [...], "genres": [{"description"}], "release_date": {"coming_soon", "date"}, "platforms": {"windows", "mac", "linux"}}}}`. About 200 requests per 5 minutes per IP, and HTTP 429 when exceeded.

The snapshot for `api_sync_game_achievements` merges the two achievement calls by API name: `{"api_name", "name", "description", "hidden", "icon_url", "icon_gray_url", "unlocked", "unlocked_at"}`, where `unlocked_at` is RFC 3339 from `unlocktime` when `achieved` is 1.

Release dates come as strings like `"15 Jan, 2025"`, `"Jan 15, 2025"`, `"Q3 2025"` or `"Coming soon"`. Try `"%d %b, %Y"` and `"%b %d, %Y"` with chrono, otherwise store `NULL` with the raw text in `release_date_raw`. Platforms map `windows` to `Windows`, `mac` to `macOS`, `linux` to `Linux`.

## Tasks

1. Dependencies: `futures` (for `buffer_unordered`), `tokio-stream` if the SSE stream needs it.
2. `steam.rs`: typed functions `get_owned_games`, `get_schema_for_game`, `get_player_achievements`, `get_app_details`, with serde structs that use `#[serde(default)]` for fields Steam leaves out. Distinguish "private library", "no stats", "rate limited" and other failures in the return type.
3. `sync.rs`:
   - `SyncEvent` enum (`Progress { phase, done, total }`, `Done { games, achievements_refreshed }`, `Failed { message }`) with serde tagging that matches the SSE events in API.md.
   - `SyncHub`, cloneable, holding `Arc<Mutex<HashMap<i32, broadcast::Sender<SyncEvent>>>>` for runs and a `mpsc::UnboundedSender` to the metadata worker. Methods: `start(user_id) -> Result<(), AppError>` (409 `Conflict` if running), `subscribe(user_id) -> broadcast::Receiver<SyncEvent>` (creates the channel if needed so a client can listen before a run starts), `is_running(user_id) -> bool`.
   - `run_sync(state, user_id, steam_id)`: the steps from ARCHITECTURE.md. Achievements for up to 8 games at a time with `futures::stream::iter(...).buffer_unordered(8)`. Send a progress event at least every 10 games and at the end of each phase. Release the lock in every path, including errors and panics in the task, so the user is never stuck as "syncing".
   - Metadata worker: a single `tokio::spawn`ed loop started in `main.rs`. It receives `user_id`s, calls `api_get_games_missing_metadata`, and fetches `appdetails` one at a time with `tokio::time::sleep(Duration::from_millis(1500))` between calls. On 429 it waits 60 seconds and retries the same game. On `success: false` it calls `api_upsert_game` with the title only, so the game is marked as synced. It skips app IDs it already processed in this process lifetime.
4. `db.rs`: `import_owned_game`, `sync_game_achievements` (a `CALL`), `mark_user_synced`, `get_games_missing_metadata`, `upsert_game`.
5. `routes/sync.rs`: `POST /api/sync` and `GET /api/sync/events` with axum's `Sse` and `KeepAlive`. The first event is `state`.
6. `routes/me.rs`: set `syncing` from the hub, and start a background run when `steam_synced_at` is null or older than an hour and nothing is running.
7. Tests with saved JSON fixtures, no network:
   - Parsing each Steam response, including the private library and no-stats cases.
   - Merging schema and player achievements into the snapshot.
   - Release date parsing for the formats above.
   - The rule that picks which games get an achievement refresh (`is_new && hours > 0` or `last_played > previous_sync`). Make it a small pure function so it can be tested.
8. Update `docs/ARCHITECTURE.md` and `docs/API.md` where the code differs.

## Acceptance

- After logging in, `curl -N -b <cookie> localhost:3000/api/sync/events` in one terminal and `curl -X POST -H "Origin: http://localhost:3000" -b <cookie> localhost:3000/api/sync` in another shows progress events and then `done`.
- `library_entries` has a row per owned game, unplayed games are `backlog`, played games are `playing`, achievements exist for played games with achievements, and `users.steam_synced_at` is set.
- A second sync right after the first refreshes achievements for 0 games (unless something was played in between) and finishes in a few seconds.
- A second `POST /api/sync` during a run returns 409.
- Within a few minutes, `games.metadata_synced_at` fills in and the log shows no 429 storms.
- Setting a game to `dropped` by hand and syncing again keeps it `dropped`.
- `cargo fmt --check`, `cargo clippy --all-targets -- -D warnings` and `cargo test` pass.

## Concepts used

- `tokio::spawn` and background tasks.
- Channels: `broadcast` for fan-out to SSE listeners, `mpsc` for a work queue.
- `Arc<Mutex<...>>` for shared state and keeping a lock short.
- Streams and `buffer_unordered` for bounded concurrency.
- Server-Sent Events.
- serde attributes for messy external JSON (`default`, `rename`, `Option`).
- Rate limiting by spacing requests.

## Commit message

`feat(sync): import steam library and achievements with sse progress`

## Handoff

What changed:

- New dependency: `futures-util` 0.3.34 (default features off, `std`). It was already in `Cargo.lock` through sqlx and reqwest, so the lock only gains one line.
- `steam.rs`: `SteamError` (`PrivateLibrary`, `NoStats`, `RateLimited`, `Failed`) with `From<SteamError> for AppError`, and `get_owned_games`, `get_schema_for_game`, `get_player_achievements`, `get_app_details`. Each one splits into a network part and a pure `parse_*` function, which the tests call. `get_app_details` returns a ready `GameMetadata` (developer, parsed release date, raw date, genres, platforms).
- `sync.rs`: `SyncEvent`, `SyncHub`, `spawn_run`, `run_sync`, `needs_achievement_refresh`, `merge_achievements` and `metadata_worker`.
- `db.rs`: `import_owned_game`, `sync_game_achievements`, `mark_user_synced`, `get_games_missing_metadata`, `upsert_game`.
- `routes/sync.rs`: `POST /api/sync` and `GET /api/sync/events`. `routes/me.rs` starts a run when the last sync is null or more than an hour old and returns the real `syncing`. `main.rs` adds `sync` to `AppState` and spawns the metadata worker.
- Tests (8 new, 13 in total): every Steam parser with fixtures in `backend/fixtures/steam/` including private library, no stats and `success: false`, release dates, the refresh rule, the merge and the SSE event JSON.
- `docs/ARCHITECTURE.md` (the "Sync" section is rewritten to match the code) and `docs/API.md` (status line and SSE details).

Differences from the plan and choices the step didn't spell out:

- `futures-util` instead of `futures`, and no `tokio-stream`. The SSE stream is `stream::unfold` over the broadcast receiver.
- The refresh rule has a third case: without a previous sync time, every game with playtime is refreshed. Without it, a run after a failed first run would refresh nothing, because the entries are no longer new and there is no time to compare with.
- `SyncHub` also keeps a set of running users next to the channels, both behind one `std::sync::Mutex`. `start` only takes the lock; `sync::spawn_run` takes it and spawns the run.
- When some achievement refreshes fail, the run still ends with `done` (the library is imported), logs the failures and doesn't set `steam_synced_at`. The step text said "`done`, or `failed`" without saying which one this case is.
- `GetPlayerAchievements` is skipped when the schema has no achievements. That saves one call for each game without achievements.
- Hours go to the DB unrounded (`playtime_forever / 60` as `Decimal`), the `NUMERIC(7, 1)` column rounds them. This keeps the step 2 rule that a game played for 1 minute starts as `playing`.
- A game without a name in `GetOwnedGames` is imported as `App <appid>`, because the DB rejects a blank title and one game shouldn't fail the whole run.
- Several developers are stored joined with `, `.
- The worker uses the title from our DB for `api_upsert_game`, not the store's name, so import and metadata don't keep overwriting each other's title.
- The worker counts failed app IDs as processed too, so a broken app is tried once per process lifetime.
- `SyncEvent` is `#[serde(untagged)]` with a `name()` method for the SSE event name.

How it was checked: `cargo fmt --check`, `cargo clippy --all-targets -- -D warnings` and `cargo test` pass. With the server running and a temporary user and session created in psql (and deleted after): `/api/sync/events` sends `state` with `running: false`, `POST /api/sync` without `Origin` is 403, with it 202, and a second POST right after is 409. With a fake Steam ID, Steam answered 400 and the stream got `failed` with that message. `GET /api/me` started a run on its own and returned `syncing: true`. The session token and the API key don't appear in the log.

Not checked yet, needs the owner with a real Steam account (one login, then the curl commands from the acceptance list):

- A full sync: rows in `library_entries`, `backlog` and `playing`, achievements, `steam_synced_at`, and a fast second sync with 0 refreshes.
- The metadata worker filling `games.metadata_synced_at` without 429 storms.
- A `dropped` entry staying `dropped` after a sync.
- The Rust bindings of `Decimal`, JSONB and `TEXT[]` against the real routines. Nothing above reached `api_import_owned_game`, `api_sync_game_achievements` or `api_upsert_game`.
- TODO: the fixtures were written by hand after Steam's documented shapes, not saved from real responses. `owned_games_empty.json` (`{"response": {"game_count": 0}}`) is a guess at what a public but empty library returns. If a real empty library comes back as `{"response": {}}`, it is reported as private.

For the next steps:

- While a user has never synced successfully, every `GET /api/me` without an active run starts a new run. If Steam keeps failing, a page that calls `/api/me` often would start a run each time. Step 7 should call it once per page load.
- `POST /api/sync` returns 202 before anything is fetched. Errors such as a private library come only as a `failed` SSE event, so `sync.html` has to listen to `/api/sync/events`, ideally before it POSTs.
- The step 1 TODO about the connection `TimeZone` is still open.
