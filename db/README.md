# Database

The `db/` directory contains the PostgreSQL 17 schema, database API, reset
tools, and SQL tests.

## Files

- `schema.sql` — creates tables, constraints, indexes, and fixed platform rows.
- `api.sql` — creates read views, trigger functions, triggers, and functions and
  procedures for the Rust API. Apply it after `schema.sql`.
- `test.sql` — creates temporary test fixtures, exercises the API, triggers,
  transaction rollback, and indexes, then rolls its fixtures back.
- `clean.sql` — drops the configured database and role. This is destructive.
- `reset.sh` — removes and recreates the database and role, then applies
  `schema.sql` and `api.sql`. It does not currently run `test.sql`.
- `practice.sql`, `practice2.sql`, `practice3.sql` — standalone SQL practice
  files just for me to revise sql. They are not part of the reset workflow and may use older tables.
- `README.md` — basically this file you're reading now.

## Resetting and testing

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

## Schema

The schema has eleven tables:

| Table               | Purpose                                                                             |
| ------------------- | ----------------------------------------------------------------------------------- |
| `users`             | Steam users, profile details, and the last Steam sync time.                         |
| `games`             | Game catalogue, including parsed and raw Steam release-date values.                 |
| `genres`            | Genre reference data.                                                               |
| `platforms`         | Supported-platform reference data; initially Windows, macOS, and Linux.             |
| `game_genres`       | Many-to-many relationship between games and genres.                                 |
| `game_platforms`    | Many-to-many relationship between games and supported platforms.                    |
| `library_entries`   | One entry per user and game, including status and cached Steam playtime.            |
| `achievements`      | Achievement metadata for a game, identified by its Steam API name.                  |
| `user_achievements` | Achievements unlocked by each user, with the unlock timestamp.                      |
| `play_sessions`     | User-authored notes attached to a library entry; these are not timed sessions.      |
| `goals`             | A user's `beat` or `complete` goal for a game, with active/achieved/dropped status. |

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
- `hours_played` is cached from Steam data for fast reads. It is updated through
  `api_set_steam_playtime`; it is not calculated from notes.
- `release_date` is the parsed date, when available. `release_date_raw` preserves
  Steam's original text, including values that do not represent a specific date.
- A row in `user_achievements` represents an unlock. `unlocked_at` is required.
- Deleting a user or game cascades to its dependent library, goal, and
  achievement data.

### Indexes

Primary keys and unique constraints create indexes automatically. The schema
also defines these explicit indexes:

- `idx_entries_game` — look up library entries by game.
- `idx_ua_achievement` — look up users who unlocked an achievement.
- `idx_sessions_entry` — look up notes attached to a library entry.
- `idx_goals_user` and `idx_goals_game` — look up goals by user or game.

Separate indexes on `library_entries.user_id` and `achievements.game_id` are
unnecessary because the unique indexes on `(user_id, game_id)` and
`(game_id, api_name)` already start with those columns.

## Database API

The views and callable routines are defined in `api.sql`.

### Views

- `vw_game_catalog` — game metadata with genre and platform arrays.
- `vw_library_entries` — library entries joined with game details.
- `vw_achievement_progress` — total and unlocked achievements per user and
  game, with the achievement percentage.
- `vw_goal_progress` — goals joined with library and achievement progress.
- `vw_hours_by_genre` — game counts and cached Steam hours grouped by genre.
- `vw_user_dashboard` — library counts, cached hours, and achievement totals
  per user.

### Write routines

| Routine                                                      | Purpose                                                                                                                       |
| ------------------------------------------------------------ | ----------------------------------------------------------------------------------------------------------------------------- |
| `api_upsert_user(steam_id, display_name, avatar_url)`        | Creates or refreshes a Steam user and returns the user ID.                                                                    |
| `api_upsert_genres(names[])`                                 | Inserts missing genres and returns their IDs and names.                                                                       |
| `api_upsert_game(...)`                                       | Inserts or refreshes game metadata, then replaces its genre and platform links from the supplied arrays. Returns the game ID. |
| `api_add_library_entry(user_id, game_id, status)`            | Adds a user's game entry; if it already exists, returns the existing entry ID.                                                |
| `api_set_library_status(entry_id, status)`                   | Changes a library status. The completion trigger validates `completed`.                                                       |
| `api_set_steam_playtime(user_id, game_id, hours)`            | Updates cached playtime and the user's Steam sync timestamp.                                                                  |
| `api_sync_game_achievements(user_id, game_id, achievements)` | Synchronizes the full achievement snapshot, unlocks, library completion status, and active completion goals.                  |
| `api_add_play_session(entry_id, notes)`                      | Adds a note to a library entry and returns its ID.                                                                            |
| `api_create_goal(user_id, game_id, goal_type)`               | Creates a `beat` or `complete` goal and returns its ID.                                                                       |
| `api_complete_goal(goal_id)`                                 | Achieves an active goal and updates its library entry. A `complete` goal requires 100% of the game's achievements.            |
| `api_drop_goal(goal_id)`                                     | Marks an active goal as dropped.                                                                                              |

`api_sync_game_achievements` expects a **complete JSON array** containing one
user's achievement state and the game's achievement catalogue. Each item has an
`api_name`, optional `name`, `description`, and `hidden`, an `unlocked` boolean,
and an optional `unlocked_at` timestamp. Achievements missing from the supplied
catalogue are removed. A fully unlocked game becomes `completed`; if a newly
added achievement means a previously completed game is no longer at 100%, it
becomes `beaten`.

The procedure's changes are atomic. It does not commit internally, so its
caller can control the transaction and roll it back if needed.

### Read routines

- `api_get_user(user_id)`
- `api_get_game_catalog()`
- `api_get_game(game_id)`
- `api_get_genres()`
- `api_get_platforms()`
- `api_get_library(user_id)`
- `api_get_achievements(game_id, user_id)` — `user_id` is optional.
- `api_get_play_sessions(user_id, entry_id)`
- `api_get_goals(user_id)`
- `api_get_dashboard(user_id)`
- `api_get_hours_by_genre(user_id)`

The Rust API can call read functions with `SELECT` and invoke achievement sync
with `CALL`.
