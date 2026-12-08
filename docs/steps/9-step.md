# Step 9: End-to-end pass, README, docs refresh

## Goal

Walk through kompu as a real user from a fresh database, fix what's broken, and leave the docs describing the system exactly as it is.

## Read first

- `AGENTS.md`
- `docs/PLAN.md` and every handoff in `docs/steps/`
- `docs/ARCHITECTURE.md`, `docs/API.md`, `docs/DATABASE.md`

## Context

Earlier steps each checked their own part. This step checks the whole flow and the places where parts meet: login to sync, sync to library, game page to dashboard, and revocation across browsers. Fixes found here are small. If something needs a redesign, write it down under "Deferred" in `PLAN.md` and ask instead of rebuilding it.

## Tasks

1. From a clean state: `./db/reset.sh`, `db/test.sql`, `cargo run`, then in a browser:
   - Log in, watch the first sync, browse the library by status.
   - Open a played game: achievements with icons, change status, add, edit and delete a note, create each goal type, complete one and drop one.
   - Check the goals page and the dashboard, wait for metadata to finish and check hours by genre.
   - Play a game on Steam for a few minutes (or wait for real activity), click "Sync now", and check only that game's achievements were refreshed and its hours changed.
   - Log in from a second browser, revoke it from the first on the sessions page, and check the second is logged out.
   - Try a private profile or private game details if one is available, and check the message.
2. Check the security list once more:
   - The `sessions` table has no plain tokens and the logs contain no tokens, cookies or the Steam key (`grep` the log output).
   - A POST without `Origin` gets 403.
   - IDs belonging to another user get 404 on every endpoint that takes one.
   - The CSP header is on every response, including static files and errors.
3. Fix the bugs found, each with a test where the fix is in the DB or in a pure Rust function.
4. Write `README.md`: what kompu is, the stack, requirements (PostgreSQL 17, Rust stable, a Steam Web API key), setup (`.env` from `.env.example`, `./db/reset.sh`, `cargo run` in `backend/`), how to run the checks, and a link to `docs/`. The README is casual and lowercase, the rest of `docs/` keeps normal capitalization.
5. Make `docs/ARCHITECTURE.md` and `docs/API.md` describe what exists, remove every "planned" marker, and tick all steps in `PLAN.md`.
6. Add anything learned that belongs in later work to "Deferred" in `PLAN.md`.

## Acceptance

- Every item in task 1 works in Chrome or Firefox from a fresh database.
- All checks from `AGENTS.md` pass.
- No "planned" markers remain in `docs/`.

## Concepts used

- End-to-end testing by hand with a checklist.
- Reading logs to confirm what a sync did.
- Keeping docs honest about the current state.

## Commit message

`docs: add readme and align docs with the built system`

## Handoff

Status: tasks 2, 4, 5 and 6 are done. Task 1 (the browser walk-through with a real Steam login) needs the owner and is not done yet, so the step is not ticked in `PLAN.md`. No bugs were found, so task 3 changed nothing.

What changed:

- `README.md`: new.
- `docs/ARCHITECTURE.md`: the intro no longer lists what is built per step or mentions "planned", "Built so far" is now "Files", and the Safari TODO is a plain statement.
- `docs/API.md`: the status line with step numbers is gone.
- `docs/PLAN.md`: two items under "Deferred" (DB length checks from the step 6 TODO, real Steam fixtures from the step 5 TODO).

How it was checked: `db/test.sql`, `cargo fmt --check`, `cargo clippy --all-targets -- -D warnings` and `cargo test` (20 tests) pass. `reset.sh` was not run, because the dev DB holds the owner's real synced library (92 games, metadata complete, all posters and headers stored, 3842 achievement icons, all on `steamcdn-a.akamaihd.net`, which the CSP allows). A second server ran on port 3001 with two temporary users (B with a session, A with a session, a fake game, a note and a goal), deleted after:

- User B gets 404 on all 12 routes that take one of A's IDs (entry, its achievements, notes and goals, note PATCH and DELETE, goal create, complete and drop, session DELETE). A's note and status were unchanged after.
- A POST without `Origin` or with a foreign one is 403, including `/auth/logout`.
- The three security headers are on `/api/health`, a static page, a JS file, a 404, a 401, axum's plain-text 400, the `/auth/steam` redirect, a 403 and a 422.
- `sessions` has only `token_hash` (32 bytes), no token column. The server log at `debug` level has neither session token, no `key=`, no cookie name and no `Cookie` header.

Still to do by the owner, in Chrome or Firefox (task 1):

- `./db/reset.sh` (drops the current data), `db/test.sql`, restart the server on port 3000.
- Log in, watch the first sync, browse the library by status.
- A played game: achievements with icons, change status, add, edit and delete a note, each goal type, complete one and drop one.
- Goals page and dashboard, hours by genre after metadata finishes.
- Play a game for a few minutes, "Sync now", and check in the log that only that game's achievements were refreshed and its hours changed.
- Log in from a second browser, revoke it from the first on the sessions page, check the second goes to the login page.
- A private profile or private game details, if one is available.

Open question: `api_get_goals_achieved_by_month` groups by month in the connection's `TimeZone` (the step 1 TODO). The dev server's default is `Asia/Almaty`, so months follow local time. Either leave it, or set UTC on the backend's connections. Not decided.
