# Step 2: DB for the Steam import, auto-status and incremental sync

## Goal

The DB can take a raw `GetOwnedGames` entry and do the right thing with one call: create the game if needed, create or update the library entry, and pick the starting status. It also exposes the few reads the sync code needs to decide what to fetch next. No Rust in this step.

## Read first

- `AGENTS.md`
- `docs/steps/1-step.md`, especially its handoff
- `docs/ARCHITECTURE.md`, section "Sync"
- `db/schema.sql`, `db/api.sql` (`api_upsert_game`, `api_add_library_entry`, `api_set_steam_playtime`, `api_sync_game_achievements`)

## Context

Sync works in two speeds. `GetOwnedGames` returns every owned game in one call with `appid`, `name`, `playtime_forever` (minutes) and `rtime_last_played` (Unix seconds, 0 if never played). The backend converts minutes to hours and seconds to a timestamp before calling the DB. Metadata (developer, genres, platforms, release date) comes later from a rate-limited endpoint, so a game must be able to exist with only a title.

`api_upsert_game` replaces genres and platforms and overwrites the developer, so the import must not call it. Today it also turns a missing developer into `'Unknown'`. After this step a missing developer is `NULL`, meaning "not loaded yet or Steam doesn't say".

The auto-status rule: a new entry starts as `backlog` when hours are 0 and `playing` otherwise. Import never changes the status of an existing entry. Only the user and achievement sync change status after that.

## Tasks

### Schema

1. `games.developer` becomes nullable.
2. `games`: add `metadata_synced_at TIMESTAMPTZ`.
3. `library_entries`: add `last_played_at TIMESTAMPTZ`.

### Routines and views

4. `api_upsert_game`: store `NULLIF(BTRIM(p_developer), '')` instead of `'Unknown'`, and set `metadata_synced_at = now()` on insert and update. It is now the metadata writer.
5. `vw_library_entries`: add `le.last_played_at`.
6. New:

   ```sql
   api_import_owned_game(
     p_user_id INTEGER,
     p_steam_app_id INTEGER,
     p_title TEXT,
     p_hours_played NUMERIC,
     p_last_played_at TIMESTAMPTZ
   ) RETURNS TABLE (
     game_id INTEGER,
     entry_id INTEGER,
     is_new BOOLEAN,
     previous_last_played_at TIMESTAMPTZ
   )
   ```

   - Reject a blank title or negative hours with `22023`, `P0002` if the user doesn't exist.
   - Insert the game with only `steam_app_id` and `title`. On conflict update only the title when it differs. Don't touch developer, dates, genres, platforms or `metadata_synced_at`.
   - Read the existing entry's `last_played_at` (if any) before writing, to return as `previous_last_played_at`.
   - Insert the entry with status `CASE WHEN p_hours_played > 0 THEN 'playing' ELSE 'backlog' END`. On conflict update only `hours_played` and `last_played_at`.
   - `is_new` is true when the entry was inserted by this call. `INSERT ... ON CONFLICT ... RETURNING (xmax = 0)` is the usual trick; a `SELECT` before the insert is fine too and easier to read.
7. New `api_mark_user_synced(p_user_id) RETURNS TIMESTAMPTZ`: sets `users.steam_synced_at = now()` and returns it, `P0002` if the user doesn't exist.
8. New `api_get_games_missing_metadata(p_user_id) RETURNS TABLE (game_id INTEGER, steam_app_id INTEGER, title TEXT)`: games in this user's library with `metadata_synced_at IS NULL`, ordered by the entry's `hours_played DESC` so played games get metadata first.
9. New `api_get_metadata_progress(p_user_id) RETURNS TABLE (games_total BIGINT, games_with_metadata BIGINT)`.
10. Remove `api_set_steam_playtime`. The import replaces it and it would also set `steam_synced_at` too early. Keep `api_add_library_entry`, tests use it for fixtures, but the backend never calls it.

### Tests

11. Update tests that used `api_set_steam_playtime` or relied on the `'Unknown'` developer.
12. Add tests:
    - Import of a new game with 0 hours creates the game with a null developer and null `metadata_synced_at`, and an entry with status `backlog`, `is_new = true`.
    - Import with hours above 0 creates a `playing` entry.
    - A second import updates hours and `last_played_at`, returns `is_new = false` and the previous `last_played_at`, and doesn't change the status. Set the status to `dropped` first and check it stays `dropped`.
    - Import of a game that already has metadata (from `api_upsert_game`) keeps its developer, genres and platforms.
    - A completed entry stays completed after import.
    - `api_upsert_game` sets `metadata_synced_at`, and the game disappears from `api_get_games_missing_metadata`.
    - `api_get_metadata_progress` counts correctly.
    - `api_mark_user_synced` sets `steam_synced_at`.
    - Negative hours and blank titles are rejected.

### Docs

13. Update `docs/DATABASE.md` and, if anything differs, `docs/ARCHITECTURE.md` and `docs/API.md`.

## Acceptance

- `./db/reset.sh` succeeds and `db/test.sql` passes.
- `grep -n api_set_steam_playtime db/` finds nothing outside practice files.

## Concepts used

- `INSERT ... ON CONFLICT DO UPDATE` and choosing which columns an upsert may touch.
- Detecting insert vs update in an upsert.
- Nullable columns as "not loaded yet" markers.
- Why import must not overwrite state a user or another process owns.

## Commit message

`feat(db): add steam library import with auto-status and sync markers`

## Handoff

What changed:

- `db/schema.sql`: `games.developer` is nullable, new `games.metadata_synced_at` and `library_entries.last_played_at`.
- `db/api.sql`: `api_upsert_game` stores a blank developer as null and sets `metadata_synced_at`. `vw_library_entries` has `last_played_at`. New `api_import_owned_game`, `api_mark_user_synced`, `api_get_games_missing_metadata` and `api_get_metadata_progress`. `api_set_steam_playtime` is removed.
- `db/test.sql`: the old playtime call now goes through the import, and a new `-- steam import --` section covers the tests from task 12, plus an unknown user for both new write routines.
- `docs/DATABASE.md`: table rows, key rules, the new routines and a paragraph on the import. `docs/ARCHITECTURE.md` and `docs/API.md` already matched, so they are unchanged.
- Outside the step: `scripts/db-start.sh` and `scripts/db-stop.sh` run a local PostgreSQL with its data in `.pgdata/` (gitignored), described in `docs/DATABASE.md` and the layout in `AGENTS.md`.

Small choices the step didn't spell out:

- `api_import_owned_game` also rejects a null `steam_app_id` with `22023`. A null would bypass `uq_games_steam_app_id` and create a new game on every import.
- It uses `ON CONFLICT ON CONSTRAINT uq_entry` instead of `ON CONFLICT (user_id, game_id)`, because `game_id` is also an output column of the function and PL/pgSQL would see the name as ambiguous.
- It finds `is_new` and `previous_last_played_at` with a `SELECT` before the upsert, not with `xmax = 0`.
- The game's title is only updated when it differs from the stored one.
- The auto-status compares the hours as given (`p_hours_played > 0`), before they are rounded to `NUMERIC(7, 1)`. A game played for 1 minute starts as `playing` with 0.0 hours.

For the next steps:

- Step 5 converts `playtime_forever` minutes to hours and `rtime_last_played` to a timestamp, passing null when it is 0.
- The step 1 TODO about the connection `TimeZone` for `api_get_goals_achieved_by_month` is still open.
- On the owner's machine, connections to `localhost` hang because IPv6 loopback traffic is dropped. Use `127.0.0.1` (for example `PGHOST=127.0.0.1`, and in `DATABASE_URL` in step 3) until that is fixed.
