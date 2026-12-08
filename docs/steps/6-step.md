# Step 6: Library, notes, goals and dashboard endpoints

## Goal

Every endpoint in `docs/API.md` under Library, Notes, Goals and Dashboard exists and behaves as documented. After this step the backend is complete for the first version.

## Read first

- `AGENTS.md`
- `docs/API.md`, completely
- `docs/ARCHITECTURE.md`, "Errors" and the image URL paragraph under "Sync"
- The handoffs of steps 1 to 4 (step 5 is independent of this one), `backend/src/db.rs`, `backend/src/error.rs`, `backend/src/auth.rs`

## Context

These handlers are thin. Each one takes `AuthUser`, validates the input shape, calls one or a few `db::` functions and returns JSON. Validation in the handler is for clear 422 messages: status and goal type values, note length (1 to 10000 characters after trimming), custom goal title (required, at most 200 characters). The DB checks the same things again.

`poster_url` and `poster_fallback_url` are added to every `LibraryEntry` in the handler or in a `From` conversion from the DB row, using the URL pattern in ARCHITECTURE.md.

## Tasks

1. `db.rs`: `get_library`, `get_entry`, `set_library_status`, `get_achievements`, `get_play_sessions`, `add_play_session`, `update_play_session`, `delete_play_session`, `get_goals`, `create_goal`, `complete_goal`, `drop_goal`, `get_dashboard`, `get_hours_by_genre`, `get_goals_achieved_by_month`, `get_metadata_progress`. Row structs derive `sqlx::FromRow` and `serde::Serialize`.
2. `routes/library.rs`: the four Library endpoints.
3. `routes/notes.rs`: the four Notes endpoints. POST returns 201.
4. `routes/goals.rs`: the five Goals endpoints. Create, complete and drop return the goal re-read through `get_goals`; create returns 201.
5. `routes/dashboard.rs`: `GET /api/dashboard` with the combined shape from API.md.
6. Validation helpers live in the route file that uses them. Don't add a validation framework.
7. Tests:
   - The validation functions (status values, goal types, note and title lengths).
   - The poster URL builder.
   - TODO for a later step: integration tests against a test database. Not required here.
8. Update `docs/API.md` so every response shape matches the real JSON.

## Acceptance

With a synced user and their session cookie (and `-H "Origin: http://localhost:3000"` on writes):

- `GET /api/library` and `GET /api/library?status=playing` return entries with poster URLs that load in a browser.
- `PATCH /api/library/<id>` with `{"status":"beaten"}` works, and with `{"status":"completed"}` on a game with locked achievements returns 422.
- Notes: create, list, edit (`updated_at` set), delete.
- Goals: create `beat`, `complete` and a `custom` with a title. A `custom` without a title returns 422. Two goals of the same type on one game are allowed. Complete and drop work and the second complete returns 422.
- Using an `entry_id`, note ID or goal ID that belongs to another user returns 404. Log in as a second Steam account, or insert a second user with a session by hand, to check this.
- `GET /api/dashboard` returns all four parts.
- `cargo fmt --check`, `cargo clippy --all-targets -- -D warnings` and `cargo test` pass.

## Concepts used

- axum `Path`, `Query` and `Json` extractors, and returning `(StatusCode, Json<T>)`.
- `sqlx::FromRow` and mapping PostgreSQL types to Rust types.
- `Option<T>` for nullable columns and optional input.
- Combining several async calls in one handler, and `tokio::try_join!` to run them concurrently.

## Commit message

`feat(backend): add library, notes, goals and dashboard endpoints`

## Handoff

What changed:

- `db.rs`: the 16 functions from task 1, plus `get_play_session`. Row structs `LibraryEntry`, `Achievement`, `Note`, `Goal`, `DashboardTotals`, `GenreHours`, `GoalsInMonth`, `MetadataProgress`. Each query names its columns, so `user_id`, `display_name` and the unused `game_id`/`game_title` columns don't reach the JSON.
- `routes/library.rs`, `routes/notes.rs`, `routes/goals.rs`, `routes/dashboard.rs`, wired in `main.rs`. The poster URL builder and the response `LibraryEntry` (the DB row flattened plus the two poster fields) are in `routes/library.rs`.
- `error.rs`: `From<JsonRejection> for AppError`. Handlers with a body take `Result<Json<T>, JsonRejection>`, so a broken or incomplete body gets the usual JSON error with 422 instead of axum's plain text.
- `db/api.sql`: new `api_get_play_session(user_id, id)`, with checks in the `-- note edits --` section of `db/test.sql`. Agreed with the owner during the step: POST and PATCH on notes return a `Note`, and nothing could read one note by its ID.
- Tests (5 new, 18 in total): status values, goal types and titles, note and title lengths (counted in characters, not bytes), the poster URLs.
- `docs/API.md` (status line, nullable fields, 404 on list endpoints, note routines, goal details), `docs/ARCHITECTURE.md` (status, route files, 422 for handler checks and bad bodies), `docs/DATABASE.md` (the new routine).

Differences from the plan and choices the step didn't spell out:

- The step says the DB checks the same things as the handlers. It doesn't check the lengths: the note limit (10000) and the title limit (200) exist only in the handlers. The DB only rejects blank notes and blank `custom` titles. The owner decided to keep it that way for now. TODO: add `char_length` checks in the DB in a later change.
- `api_get_achievements`, `api_get_play_sessions` and `api_get_goals` return an empty list for someone else's entry. To get the 404 the acceptance asks for, the three list handlers run `db::get_entry` next to the list with `tokio::try_join!`.
- `api_get_entry`, `api_get_play_session` and `api_get_dashboard` return no row instead of raising `P0002`, like `api_get_user`, so `db.rs` turns that into `AppError::NotFound`.
- Complete and drop re-read with `api_get_goals(user_id, NULL)` and pick the goal, because the goal routes have no `entry_id`. Create reads only the entry's goals.
- `poster_url` and `poster_fallback_url` are null when `steam_app_id` is null. The column is nullable, but every imported game has one.
- A `title` on `beat` and `complete` goals is accepted and stored, with the same 200 character limit. The API didn't say.
- The `?status=` filter on `GET /api/library` is checked too, so an unknown value is 422 instead of an empty list.
- Rust's `trim` removes all whitespace, `BTRIM` in the DB only spaces. A note of only newlines is 422 in the handler, the DB would store it.
- `WithRejection` from axum-extra would also work but needs its `with-rejection` feature, which changes `Cargo.lock`. No dependency changed in this step.
- A bad path parameter (`/api/notes/abc`) still gets axum's plain-text 400.

How it was checked: `cargo fmt --check`, `cargo clippy --all-targets -- -D warnings` and `cargo test` pass. `db/test.sql` passes. `reset.sh` was not run, because the dev DB held the owner's user and session from a real login: the new function was applied on its own with `CREATE OR REPLACE`, which is the same SQL a reset would run. With the server running and two temporary users, sessions and one game (Portal 2, app 620, with metadata and 2 achievements, 1 unlocked) created in psql and deleted after, every acceptance item was checked with curl: library and the `playing` filter with poster URLs, `beaten` works and `completed` is 422, notes create (201, trimmed), list, edit (`updated_at` set) and delete (204), goals `beat` twice, `complete` and `custom` (201), `custom` without a title 422, complete and drop, second complete 422, completing the `complete` goal with a locked achievement 422, user B on user A's entry, note and goal IDs 404 on all 11 routes, the dashboard with all four parts, 401 without a cookie, 403 without `Origin`. Both poster URLs load as `image/jpeg` after one 301 to `shared.steamstatic.com`, which the CSP allows. The log has no tokens.

Not checked yet: the routes against a library from a real sync. Integration tests against a test database are still a TODO for a later step.

For the next steps:

- `release_date` comes as `YYYY-MM-DD`, hours and percents as JSON numbers (`12.5`, `50.0`).
- The poster host redirects to `shared.steamstatic.com`. The URL pattern is a decision in ARCHITECTURE.md, so it was left as is. If the redirect matters, the owner can switch the host.
- `goals_by_month` still groups in the connection's `TimeZone`. The step 1 TODO is still open.
