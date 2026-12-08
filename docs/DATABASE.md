# Database

The `db/` directory contains the PostgreSQL 17 schema, database API, reset
tools, and SQL tests.

## Files

- `schema.sql`: creates tables, constraints, indexes, and fixed platform rows.
- `api.sql`: creates read views, trigger functions, triggers, and functions and
  procedures for the Rust API. Apply it after `schema.sql`.
- `test.sql`: creates temporary test fixtures, exercises the API, triggers,
  transaction rollback, and indexes, then rolls its fixtures back.
- `clean.sql`: drops the configured database and role. This is destructive.
- `reset.sh`: removes and recreates the database and role, then applies
  `schema.sql` and `api.sql`. It does not currently run `test.sql`.
- `practice.sql`, `practice2.sql`, `practice3.sql`: standalone SQL practice
  files just for me to revise sql. They are not part of the reset workflow and may use older tables.

## Resetting and testing

To run a local server, use the scripts in `scripts/`:

```sh
./scripts/db-start.sh
./scripts/db-stop.sh
```

The first start creates a cluster in `.pgdata/` (gitignored) owned by your OS
user, with `trust` auth. The server listens only on `localhost:5432`, and its
log is `.pgdata/server.log`. Delete `.pgdata/` while the server is stopped to
start over.

`reset.sh` requires `psql` and a PostgreSQL administrator connection. Run it
from the project root:

```sh
./db/reset.sh
```

By default, it drops and recreates the database and role named `kompu`, using
the password `kompu_pass`. You can override these values with:

- `KOMPU_DB_NAME`
- `KOMPU_DB_ROLE`
- `KOMPU_DB_PASSWORD`
- `PGHOST`
- `PGPORT`

After a reset, the database contains the schema, API objects, and three fixed
platform rows (`Windows`, `macOS`, and `Linux`), but no test fixtures.

Run the tests separately:

```sh
PGPASSWORD="${KOMPU_DB_PASSWORD:-kompu_pass}" psql \
  -X -w \
  -h "${PGHOST:-localhost}" \
  -p "${PGPORT:-5432}" \
  -U "${KOMPU_DB_ROLE:-kompu}" \
  -d "${KOMPU_DB_NAME:-kompu}" \
  -v ON_ERROR_STOP=1 \
  -f db/test.sql
```

`test.sql` wraps its fixtures and tests in a transaction and rolls it back at
the end. It preserves data that existed before the test, but PostgreSQL
sequence values may advance.

To run only the destructive cleanup:

```sh
psql -d postgres \
  -v db_name=kompu \
  -v db_role=kompu \
  -f db/clean.sql
```

Run cleanup as a PostgreSQL administrator, connected to a maintenance database
such as `postgres`. It removes the configured application database and role.

## Backups

`scripts/db-backup.sh` writes a `pg_dump` in custom format to
`backups/<db>-YYYYMMDD-HHMMSS.dump` (gitignored) and keeps the newest 7 dumps.
It reads the same `KOMPU_DB_*`, `PGHOST` and `PGPORT` variables as `reset.sh`
and needs the server to be running. The dump is written to a `.part` file and
renamed when `pg_dump` succeeds, so a failed run never replaces a good backup.

```sh
./scripts/db-backup.sh
```

`scripts/backup-timer.sh` sets up a daily run at 03:00. It writes
`kompu-backup.service` and `kompu-backup.timer` to `~/.config/systemd/user/`
with the repo path and the directory of `pg_dump` filled in, then enables the
timer. `Persistent=true` makes a missed run happen at the next login. A run
while the database is stopped fails and shows up in the journal:

```sh
./scripts/backup-timer.sh
systemctl --user list-timers kompu-backup.timer
journalctl --user -u kompu-backup.service
```

To remove it, run `systemctl --user disable --now kompu-backup.timer` and
delete the two unit files.

To restore a dump into the `kompu` database, replacing what is there:

```sh
PGPASSWORD=kompu_pass pg_restore -w -h localhost -U kompu -d kompu \
  --clean --if-exists --no-owner backups/kompu-YYYYMMDD-HHMMSS.dump
```

## Schema

The schema has twelve tables:

| Table               | Purpose                                                                                           |
| ------------------- | ------------------------------------------------------------------------------------------------- |
| `users`             | Steam users, profile details, and the last Steam sync time.                                       |
| `sessions`          | Login sessions: the SHA-256 of the cookie token, user agent, last use, and expiry.                |
| `games`             | Game catalogue, including parsed and raw Steam release-date values and when metadata was loaded.  |
| `genres`            | Genre reference data.                                                                             |
| `platforms`         | Supported-platform reference data; initially Windows, macOS, and Linux.                           |
| `game_genres`       | Many-to-many relationship between games and genres.                                               |
| `game_platforms`    | Many-to-many relationship between games and supported platforms.                                  |
| `library_entries`   | One entry per user and game, including status, cached Steam playtime and last-played time.        |
| `achievements`      | Achievement metadata for a game, identified by its Steam API name, with icon URLs.                |
| `user_achievements` | Achievements unlocked by each user, with the unlock timestamp.                                    |
| `play_sessions`     | User-authored notes attached to a library entry; these are not timed sessions.                    |
| `goals`             | A user's `beat`, `complete`, or `custom` goal for a game, with active/achieved/dropped status.    |

### Key rules

- `library_entries` is unique on `(user_id, game_id)`: a user has one entry per
  game, regardless of platform.
- Library statuses are `backlog`, `playing`, `beaten`, `completed`, and
  `dropped`.
- `completed` means all achievements in the game's current catalogue are
  unlocked by that user. A game with no achievements cannot be marked completed.
- `beaten_at` and `completed_at` record when those milestones were first
  recorded. Their trigger fills a missing timestamp when the corresponding
  status is set.
- A completion trigger rejects `completed` unless the user has unlocked every
  achievement for the game.
- `hours_played` and `last_played_at` are cached from Steam data for fast reads.
  They are updated through `api_import_owned_game`; hours are not calculated
  from notes.
- A new library entry from the import starts as `backlog` when its hours are 0
  and `playing` otherwise. The import never changes the status of an existing
  entry; after that only the user and achievement sync change it.
- A game can exist with only a title. `developer` is null when it isn't loaded
  yet or Steam doesn't give one. `metadata_synced_at` is null until
  `api_upsert_game` has stored the game's metadata.
- `users.steam_synced_at` is set only by `api_mark_user_synced`, after a fully
  successful sync.
- `release_date` is the parsed date, when available. `release_date_raw` preserves
  Steam's original text, including values that do not represent a specific date.
- `poster_path` and `header_path` are image paths under
  `https://shared.cloudflare.steamstatic.com/store_item_assets/`, for example
  `steam/apps/620/library_600x900.jpg?t=1790187113`. Newer apps keep each image in
  a hash folder, so sync stores the paths Steam reports. Both are null until
  `api_set_game_assets` has stored them.
- A row in `user_achievements` represents an unlock. `unlocked_at` is required.
- Goal types are `beat`, `complete`, and `custom`. A `custom` goal needs a
  non-blank `title` (`ck_custom_goal_has_title`). An `achieved` goal needs
  `achieved_at` (`ck_achieved_goal_has_date`). A user can have any number of
  goals per game, including several active goals of the same type.
- `play_sessions.updated_at` is null until the note is edited for the first time.
- `sessions.token_hash` is exactly 32 bytes (a SHA-256 digest) and unique. The
  raw token is never stored, so a leaked database can't be used to log in. A
  session ends 7 days after `last_seen_at` or at `expires_at`, which is set to
  30 days after creation. These limits are repeated as literals in
  `api_create_session`, `api_get_session_user` and `api_get_sessions`, so a
  change has to touch all three.
- Deleting a user or game cascades to its dependent library, goal, session, and
  achievement data.

### Indexes

Primary keys and unique constraints create indexes automatically. The schema
also defines these explicit indexes:

- `idx_entries_game`: look up library entries by game.
- `idx_ua_achievement`: look up users who unlocked an achievement.
- `idx_sessions_entry`: look up notes attached to a library entry.
- `idx_goals_user` and `idx_goals_game`: look up goals by user or game.
- `idx_sessions_user`: look up a user's login sessions.

Separate indexes on `library_entries.user_id` and `achievements.game_id` are
unnecessary because the unique indexes on `(user_id, game_id)` and
`(game_id, api_name)` already start with those columns. Session lookup by token
uses the index of `uq_sessions_token_hash`.

## Database API

The views and callable routines are defined in `api.sql`.

### Ownership

Every user-scoped routine takes `p_user_id` and only reads or changes that
user's rows. When a routine finds no matching row, it raises `P0002`
with the same message whether the row is missing or belongs to another user,
for example `Library entry 5 not found`. Read routines for a single row raise
it when the row isn't the user's, and list routines for one entry raise it
when the entry isn't the user's. A list that is only empty returns no rows.

### Views

- `vw_game_catalog`: game metadata and image paths with genre and platform arrays.
- `vw_library_entries`: library entries joined with game details, including
  `steam_app_id` and `last_played_at`.
- `vw_achievement_progress`: total and unlocked achievements per user and
  game, with the achievement percentage.
- `vw_goal_progress`: goals with their `entry_id`, `steam_app_id`, `title`,
  `created_at`, and `achieved_at`, joined with the library entry and
  `vw_achievement_progress` (zero counts when the entry is gone).
- `vw_hours_by_genre`: game counts and cached Steam hours grouped by genre.
- `vw_user_dashboard`: library counts, cached hours, and achievement totals
  per user. The achievement totals are sums of `vw_achievement_progress`.

### Write routines

| Routine                                                      | Purpose                                                                                                                                                   |
| ------------------------------------------------------------ | --------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `api_upsert_user(steam_id, display_name, avatar_url)`        | Creates or refreshes a Steam user and returns the user ID.                                                                                                |
| `api_upsert_game(...)`                                       | Inserts or refreshes game metadata, sets `metadata_synced_at`, then replaces its genre and platform links from the supplied arrays. Names are trimmed and blanks skipped. Missing genres are created; an unknown platform (matched case-insensitively) fails with `22023`. A blank developer is stored as null. Returns the game ID. |
| `api_import_owned_game(user_id, steam_app_id, title, hours, last_played_at)` | Imports one `GetOwnedGames` item, see below. Returns `(game_id, entry_id, is_new)`.                              |
| `api_mark_user_synced(user_id)`                              | Sets `users.steam_synced_at = now()` and returns it.                                                                                                     |
| `api_set_game_assets(steam_app_id, poster_path, header_path)` | Stores the image paths of a game. Blank paths are stored as null. Raises `P0002` for an unknown `steam_app_id`. |
| `api_add_library_entry(user_id, game_id, status)`            | Adds a user's game entry; if it already exists, returns the existing entry ID. Only tests use it; the backend imports through `api_import_owned_game`. |
| `api_set_library_status(user_id, entry_id, status)`          | Changes a library status. The completion trigger validates `completed`.                                                                                   |
| `api_sync_game_achievements(user_id, game_id, achievements)` | Synchronizes the full achievement snapshot, unlocks, icon URLs, library completion status, and active `complete` goals.                                   |
| `api_add_play_session(user_id, entry_id, notes)`             | Adds a note to the user's entry and returns its ID. Rejects null or blank notes with `22023` and stores the trimmed text.                                  |
| `api_update_play_session(user_id, note_id, notes)`           | Replaces a note's text and sets `updated_at`. Same validation as adding.                                                                                  |
| `api_delete_play_session(user_id, note_id)`                  | Deletes a note and returns its ID.                                                                                                                        |
| `api_create_goal(user_id, entry_id, goal_type, title)`       | Creates a goal on the user's entry and returns its ID. `title` is optional and trimmed; a `custom` goal without one fails with `23514`.                   |
| `api_complete_goal(user_id, goal_id)`                        | Achieves an active goal and sets `achieved_at`. `beat` sets the entry to `beaten` unless it is `completed`, `complete` sets `completed`, `custom` leaves it. |
| `api_drop_goal(user_id, goal_id)`                            | Marks an active goal as dropped.                                                                                                                          |

`api_import_owned_game` rejects a null `steam_app_id`, a blank title, or null or
negative hours with `22023`, and an unknown user with `P0002`. It creates the
game with only `steam_app_id` and `title`, or updates only the title of an
existing game, so metadata from `api_upsert_game` is kept. It creates the entry
with the auto-status rule above, or updates only `hours_played` and
`last_played_at` of an existing one. `is_new` is true when the entry was
created by this call. The auto-status uses the hours as given, before they are rounded to one
decimal, so a game played for 1 minute starts as `playing` with 0.0 hours.

`api_complete_goal` raises `23514` when the goal is not active. A `complete`
goal also fails with `23514` unless every achievement of the game is unlocked.

`api_sync_game_achievements` expects a complete JSON array containing one
user's achievement state and the game's achievement catalogue. Each item has an
`api_name`, optional `name`, `description`, `hidden`, `icon_url`, and
`icon_gray_url`, an `unlocked` boolean, and an optional `unlocked_at`
timestamp. Achievements missing from the supplied catalogue are removed. A
fully unlocked game becomes `completed` and its active `complete` goals are
achieved with `achieved_at = now()`; if a newly added achievement means a
previously completed game is no longer at 100%, it becomes `beaten`.

The procedure's changes are atomic. It does not commit internally, so its
caller can control the transaction and roll it back if needed.

### Session routines

| Routine                                                  | Purpose                                                                                                                                            |
| -------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------- |
| `api_create_session(user_id, token_hash, user_agent)`    | Deletes the user's expired and idle sessions, then creates a session that expires in 30 days. Truncates `user_agent` to 300 characters. Returns the ID. |
| `api_get_session_user(token_hash)`                       | Returns `(session_id, user_id)` for a live session and sets its `last_seen_at`, or no row. It writes, so it is not `STABLE`.                      |
| `api_get_sessions(user_id, current_session_id)`          | Lists the user's live sessions, most recently used first, with `is_current`.                                                                       |
| `api_delete_session(user_id, session_id)`                | Deletes one of the user's sessions and returns its ID.                                                                                             |
| `api_delete_user_sessions(user_id)`                      | Deletes all of the user's sessions and returns how many were deleted.                                                                              |

### Read routines

Every routine marked "raises" raises `P0002` as described under ownership.

- `api_get_user(user_id)`: one row, raises.
- `api_get_library(user_id, status)`: `status` is optional. Ordered by
  `last_played_at` newest first, never played games last, then by title.
- `api_get_entry(user_id, entry_id)`: one row, raises.
- `api_get_achievements(user_id, entry_id)`: the game's achievements with icon
  URLs and the user's unlocks. Raises.
- `api_get_play_sessions(user_id, entry_id)`: includes `updated_at`. Raises.
- `api_get_play_session(user_id, id)`: one note with the same columns, raises.
- `api_get_goals(user_id, entry_id)`: `entry_id` is optional and raises when
  given. Newest first by `created_at`, then goal ID.
- `api_get_goal(user_id, goal_id)`: one row of `vw_goal_progress`, raises.
- `api_get_goals_achieved_by_month(user_id)`: `(month, achieved)` with months as
  `YYYY-MM`, only achieved goals, ordered by month.
- `api_get_dashboard(user_id)`: one row, raises.
- `api_get_hours_by_genre(user_id)`
- `api_get_games_missing_metadata(user_id)`: `(game_id, steam_app_id, title)`
  for games in the user's library with no metadata yet, most played first.
- `api_get_games_missing_assets(user_id)`: `steam_app_id` of games in the user's
  library with neither `poster_path` nor `header_path`, ordered by app ID.
- `api_get_metadata_progress(user_id)`: `(games_total, games_with_metadata)`
  for the user's library.

The Rust API can call read functions with `SELECT` and invoke achievement sync
with `CALL`.
