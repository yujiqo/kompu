# Step 1: DB for ownership, sessions, custom goals, note edits, achievement icons

## Goal

Every user-scoped routine takes `p_user_id` and only touches that user's rows. The DB gains the `sessions` table and its routines, `custom` goals with titles and timestamps, note editing and deletion, achievement icon URLs, and the read routines the game page needs. No Rust in this step.

## Read first

- `AGENTS.md`
- `docs/ARCHITECTURE.md`, sections "The DB/backend split" and "Auth"
- `docs/API.md`, to see which routine each endpoint calls
- `docs/DATABASE.md`, `db/schema.sql`, `db/api.sql`, `db/test.sql`

## Context

There is no backend yet, so changing routine signatures breaks nothing but `test.sql`. Today `api_set_library_status`, `api_add_play_session`, `api_complete_goal` and `api_drop_goal` take only an object ID, so any user could change anyone's data once there is an API. Ownership goes into the routines as a `user_id` filter; when nothing matches they raise `P0002` with a message like `Library entry % not found`, the same message whether the row is missing or belongs to someone else.

Keep the existing style of `api.sql`: `CREATE OR REPLACE`, `LANGUAGE plpgsql` for writes, `LANGUAGE sql STABLE` for reads, `p_` parameters, `v_` variables, explicit `ERRCODE`s.

## Tasks

### Schema (`db/schema.sql`)

1. `goals`:
   - `goal_type` check becomes `IN ('beat', 'complete', 'custom')`.
   - Add `title TEXT`, `created_at TIMESTAMPTZ NOT NULL DEFAULT now()`, `achieved_at TIMESTAMPTZ`.
   - Add `CONSTRAINT ck_custom_goal_has_title CHECK (goal_type <> 'custom' OR NULLIF(BTRIM(title), '') IS NOT NULL)`.
   - Add `CONSTRAINT ck_achieved_goal_has_date CHECK (status <> 'achieved' OR achieved_at IS NOT NULL)`.
   - No uniqueness on goals: a user can have any number of goals per game.
2. `play_sessions`: add `updated_at TIMESTAMPTZ` (null until the first edit).
3. `achievements`: add `icon_url TEXT` and `icon_gray_url TEXT`.
4. New table `sessions`:

   ```sql
   CREATE TABLE sessions (
     id SERIAL PRIMARY KEY,
     user_id INT NOT NULL REFERENCES users (id) ON DELETE CASCADE,
     token_hash BYTEA NOT NULL,
     user_agent TEXT,
     created_at TIMESTAMPTZ NOT NULL DEFAULT now (),
     last_seen_at TIMESTAMPTZ NOT NULL DEFAULT now (),
     expires_at TIMESTAMPTZ NOT NULL,
     CONSTRAINT uq_sessions_token_hash UNIQUE (token_hash),
     CONSTRAINT ck_token_hash_length CHECK (octet_length(token_hash) = 32)
   );
   CREATE INDEX idx_sessions_user ON sessions (user_id);
   ```

### Views (`db/api.sql`)

5. `vw_library_entries`: add `gc.steam_app_id`.
6. `vw_goal_progress`: add `le.id AS entry_id`, `g.steam_app_id`, `gl.title`, `gl.created_at`, `gl.achieved_at`.

Views are created with `CREATE VIEW`, and since `reset.sh` drops the database, adding columns in the middle is fine.

### Routines (`db/api.sql`)

Changed signatures. Drop nothing by hand, the reset recreates everything.

7. `api_set_library_status(p_user_id, p_entry_id, p_status)`: filter by both. `P0002` if no row.
8. `api_add_play_session(p_user_id, p_entry_id, p_notes)`: verify the entry belongs to the user (`P0002`), reject null or blank notes with `22023`, store the trimmed text.
9. New `api_update_play_session(p_user_id, p_session_id, p_notes) RETURNS INTEGER`: update notes and `updated_at = now()` where the note's entry belongs to the user. `P0002` if no row, `22023` for blank notes.
10. New `api_delete_play_session(p_user_id, p_session_id) RETURNS INTEGER`: same ownership rule, returns the deleted ID.
11. `api_get_play_sessions(p_user_id, p_entry_id)`: also return `updated_at`.
12. `api_create_goal(p_user_id, p_entry_id, p_goal_type, p_title TEXT DEFAULT NULL)`: resolve `game_id` from the user's entry (`P0002` if not theirs), store `NULLIF(BTRIM(p_title), '')`. The check constraint rejects a custom goal without a title (`23514`).
13. `api_complete_goal(p_user_id, p_goal_id)`:
    - Filter by user, `P0002` if no row, `23514` if not active (keep the existing behavior).
    - `beat`: set the entry to `beaten` unless it is already `completed`. Today it downgrades `completed` to `beaten`, which is the bug to fix.
    - `complete`: set the entry to `completed`; the trigger still rejects it unless every achievement is unlocked.
    - `custom`: don't touch the entry.
    - Set `status = 'achieved', achieved_at = now()`.
14. `api_drop_goal(p_user_id, p_goal_id)`: filter by user.
15. `api_sync_game_achievements`: read `icon_url` and `icon_gray_url` from each JSON item into the new columns (both optional), and set `achieved_at = now()` where it auto-achieves `complete` goals.
16. `api_get_achievements(p_user_id, p_entry_id)`: replaces the old `(p_game_id, p_user_id)` signature. Resolve the game from the user's entry and return the same columns plus `icon_url` and `icon_gray_url`. Returns no rows if the entry isn't theirs (a read can return empty instead of raising).
17. `api_get_library(p_user_id, p_status TEXT DEFAULT NULL)`: add the optional status filter.
18. New `api_get_entry(p_user_id, p_entry_id) RETURNS SETOF vw_library_entries`: one row or none.
19. `api_get_goals(p_user_id, p_entry_id INTEGER DEFAULT NULL)`: optional filter by entry, newest first by `created_at`, then `goal_id`.
20. New `api_get_goals_achieved_by_month(p_user_id) RETURNS TABLE (month TEXT, achieved BIGINT)`: `to_char(date_trunc('month', achieved_at), 'YYYY-MM')`, only achieved goals, ordered by month.

Sessions. Put them in a new `-- sessions --` section.

21. `api_create_session(p_user_id, p_token_hash BYTEA, p_user_agent TEXT) RETURNS INTEGER`: first delete the user's expired sessions (`expires_at <= now()` or `last_seen_at <= now() - interval '7 days'`), then insert with `expires_at = now() + interval '30 days'`. Truncate `user_agent` to 300 characters.
22. `api_get_session_user(p_token_hash BYTEA) RETURNS TABLE (session_id INTEGER, user_id INTEGER)`: `LANGUAGE plpgsql`, not `STABLE`, because it writes. `UPDATE sessions SET last_seen_at = now() WHERE token_hash = p_token_hash AND expires_at > now() AND last_seen_at > now() - interval '7 days' RETURNING id, user_id`. No row means not logged in.
23. `api_get_sessions(p_user_id, p_current_session_id) RETURNS TABLE (id, user_agent, created_at, last_seen_at, expires_at, is_current BOOLEAN)`: only live sessions, `last_seen_at DESC`.
24. `api_delete_session(p_user_id, p_session_id) RETURNS INTEGER`: `P0002` if no row.
25. `api_delete_user_sessions(p_user_id) RETURNS INTEGER`: returns the number deleted.

The 7 and 30 day limits appear in more than one routine. Keep them as literals in the routines and mention them in a `COMMENT ON TABLE sessions`.

### Tests (`db/test.sql`)

26. Update every existing call to the new signatures.
27. Add tests, each in a `DO` block in the existing style:
    - User B can't set status on, add a note to, edit or delete a note of, create a goal on, complete or drop a goal of user A: each raises `no_data_found` (`P0002`).
    - `api_get_achievements`, `api_get_entry`, `api_get_play_sessions` and `api_get_goals` return nothing for another user's entry.
    - A custom goal without a title is rejected with `check_violation`; with a title it works and completing it leaves the library status unchanged.
    - Two active goals of the same type on one game are allowed.
    - Completing a `beat` goal on a `completed` entry keeps `completed`.
    - `achieved_at` is set by `api_complete_goal` and by achievement sync.
    - Editing a note sets `updated_at`; deleting removes it.
    - Achievement sync stores `icon_url` and `icon_gray_url`.
    - Sessions: create, look up by hash, lookup bumps `last_seen_at`, an expired session (set `expires_at` in the past with a direct `UPDATE` in the test) and an idle one return no row, delete one, delete all, a 31-byte hash is rejected, another user can't delete your session.
    - `api_get_goals_achieved_by_month` groups correctly.

### Docs

28. Update `docs/DATABASE.md`: tables (eleven becomes twelve), key rules, the routine tables, the new routines.
29. If a routine name or signature ended up different from `docs/API.md`, update `docs/API.md`.

## Acceptance

- `./db/reset.sh` succeeds.
- `db/test.sql` passes with `ON_ERROR_STOP=1` and prints no errors.
- `grep -n "p_user_id" db/api.sql` shows the parameter on every routine in tasks 7 to 25 except `api_get_session_user`.

## Concepts used

- PL/pgSQL: `RETURNING ... INTO`, `IF NOT FOUND`, `RAISE ... USING ERRCODE`, `RETURNS TABLE`, `RETURNS SETOF`.
- Check constraints that depend on two columns.
- `BYTEA` and `octet_length`.
- Why hashing a session token protects against a leaked database.
- `STABLE` vs `VOLATILE` functions: a function that writes can't be `STABLE`.
- Testing with nested `BEGIN ... EXCEPTION WHEN ... END` blocks.

## Commit message

`feat(db): scope routines by user and add sessions, custom goals and note edits`

## Handoff

What changed:

- `db/schema.sql`: new `sessions` table with `idx_sessions_user`. The 7 and 30 day limits are explained in `docs/DATABASE.md` instead of a `COMMENT ON TABLE sessions`, on the owner's request, to keep one copy. `goals` has `custom`, `title`, `created_at`, `achieved_at` and the two new checks. `play_sessions.updated_at`, `achievements.icon_url` and `icon_gray_url`.
- `db/api.sql`: every routine from tasks 7 to 25 as listed, plus a new `-- sessions --` section. `vw_library_entries` has `steam_app_id`, `vw_goal_progress` has `entry_id`, `steam_app_id`, `title`, `created_at`, `achieved_at`.
- `db/test.sql`: old calls use the new signatures, and new sections cover ownership, custom goals, beat on a completed entry, icon sync, note edits, sessions and goals by month. `idx_sessions_user` and `uq_sessions_token_hash` are in the index check.
- `docs/DATABASE.md`: twelve tables, new key rules, an ownership section, and the new routine tables. `docs/API.md` already matched, so it is unchanged.

Small choices the step didn't spell out:

- `api_add_play_session` and `api_update_play_session` check for blank notes before ownership, so blank notes on someone else's entry give `22023`, not `P0002`. Neither reveals whether the row exists.
- `api_create_session` raises `P0002` when the user doesn't exist, instead of a foreign key error.
- `api_get_sessions` uses `IS NOT DISTINCT FROM` for `is_current`, so a null current session ID gives `false` instead of null.
- `api_complete_goal` on a `custom` goal doesn't look at the library entry at all.
- `api_get_achievements` still returns `game_id` as its second column.
- The existing test that drops a goal for user B on the beat test game now adds a library entry for user B first, because `api_create_goal` takes an entry.

For the next steps:

- `api_get_goals_achieved_by_month` groups `achieved_at` by month in the connection's `TimeZone`. TODO: decide whether the backend sets `TimeZone` to UTC on its connections; the server default applies otherwise.
- `api_sync_game_achievements` reads `icon_url` and `icon_gray_url` from each JSON item. Step 5 has to map Steam's schema fields (`icon` and `icongray`) to these keys. TODO: check whether Steam returns full URLs there.
- `api_set_steam_playtime` is still here. Step 2 removes it.
