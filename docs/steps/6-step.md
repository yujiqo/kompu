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

To be filled in by the agent that finishes this step.
