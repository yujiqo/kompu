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

To be filled in by the agent that finishes this step.
