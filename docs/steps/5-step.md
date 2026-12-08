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

To be filled in by the agent that finishes this step.
