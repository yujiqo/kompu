# AGENTS.md

Instructions for AI coding agents working on kompu. Read this file, then [docs/PLAN.md](docs/PLAN.md), then the step file you were given in `docs/steps/`.

## What this is

kompu (full name komputeka) is a backlog tracker for Steam games. A user logs in with Steam, their library and achievements are imported, and they can set goals for games without deadlines, keep notes while playing, and look at statistics on a dashboard. Data stays in sync with Steam as much as Steam allows.

It is a PostgreSQL 17 database, a Rust backend (axum, sqlx, reqwest) and a temporary plain HTML and JS frontend (no CSS) served by the backend. It runs locally on `http://localhost:3000` for now.

## How to use the docs

- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) describes the system as it is now: components, the DB/backend split, auth, sync.
- [docs/API.md](docs/API.md) lists every HTTP endpoint with the DB routine it calls, its input and its output.
- [docs/DATABASE.md](docs/DATABASE.md) describes the tables, key rules, views and `api_*` routines, and how to reset and test the database.
- [docs/PLAN.md](docs/PLAN.md) holds the product context, the decisions already made, the step checklist and the deferred work.
- `docs/steps/N-step.md` is one scoped session of work. Each step lists what to read, the tasks, the acceptance checks, the concepts used and a suggested commit message.

Work on one step at a time. Read the handoff section of the previous step before starting. When you finish, fill in the handoff section of your step (what changed, anything that differs from the plan, what the next step needs to know) and tick the step in `PLAN.md`.

If the plan is wrong or a decision is missing, stop and ask instead of guessing. Don't re-decide things listed under decisions in `PLAN.md`.

## Layout

- `db/`: `schema.sql` (tables), `api/` (views, triggers and `api_*` routines, one file per area, applied in the order listed in `reset.sh`), `test.sql` (SQL tests), `reset.sh`, `clean.sql`. `practice*.sql` are the owner's SQL practice files, don't touch them.
- `backend/`: the Rust crate. `main.rs` (startup, router), `config.rs`, `error.rs`, `auth.rs`, `steam.rs`, `sync.rs`, and `src/db/` (SQL calls) and `src/routes/` (handlers), both with one file per area.
- `web/`: static pages, one JS file per page plus shared `api.js` and `nav.js`. No CSS.
- `docs/`: see above.
- `scripts/`: `db-start.sh` and `db-stop.sh` run a local PostgreSQL with its data in `.pgdata/`. `db-backup.sh` dumps the database to `backups/`, and `backup-timer.sh` installs a daily systemd user timer for it.

## Rules

- The DB owns invariants and state transitions: constraints, triggers, achievement sync, goal and library status changes, the library import with its auto-status rule, and every aggregation behind the dashboard. The backend owns auth, Steam I/O, sync orchestration, request validation and HTTP concerns. When a new behavior is about what data is valid or how state changes, it goes in the matching file in `db/api/` with a test in `test.sql`.
- The backend writes only through `api_*` routines and reads through `api_get_*` functions or `vw_*` views. No inline `INSERT`, `UPDATE` or `DELETE` in Rust.
- Every user-scoped routine takes `p_user_id` and filters by it, raising `P0002` when nothing matches. In the backend `user_id` only ever comes from the `AuthUser` extractor.
- Each concern has one home: Steam HTTP calls in `steam.rs`, SQL strings in `backend/src/db/`, SQLSTATE to HTTP mapping in `error.rs`, sync state in `sync.rs`. Handlers extract, validate, call `db::` or `sync::` and return JSON.
- Statuses (`backlog`, `playing`, `beaten`, `completed`, `dropped`) and goal types (`beat`, `complete`, `custom`) are English identifiers in the DB. Translation, when it comes, happens in the UI.
- The frontend renders user text (notes, goal titles, display names, game titles) with `textContent`, never `innerHTML`. No inline `<script>` or `on*=` attributes: the CSP forbids them.
- Comments are short, lowercase and explain why, not what: Steam API quirks, non-obvious values, security reasons. Don't comment code that reads clearly on its own. Don't leave commented-out code.
- Keep it simple. Don't add options, traits, abstractions or helper functions for one caller.
- Secrets live only in `.env`, which is gitignored. `.env.example` lists every variable with a safe placeholder. Never log a session token, the Steam API key or a full cookie header.

## Checks

Run these before calling a change done:

```sh
./db/reset.sh                                                     # if db/ changed
PGPASSWORD=kompu_pass psql -X -w -h localhost -U kompu -d kompu \
  -v ON_ERROR_STOP=1 -f db/test.sql                               # if db/ changed
cd backend && cargo fmt --check                                   # if backend/ changed
cd backend && cargo clippy --all-targets -- -D warnings
cd backend && cargo test
```

`reset.sh` drops the database. Only run it against the local dev database. There are no migration files yet: DB changes are edits to `schema.sql` and `db/api/` followed by a reset. A new file in `db/api/` also goes into the list in `reset.sh`.

Don't run anything that talks to the real Steam API in a loop or in tests. Manual checks against Steam use the owner's `STEAM_API_KEY` from `.env`.

## Docs

Docs change in the same change as the code: `docs/ARCHITECTURE.md` when structure or flows change, `docs/API.md` when an endpoint or routine changes, `docs/DATABASE.md` when the schema or DB API changes, and the step file's handoff section.

Everything in `docs/` uses normal capitalization and follows these rules:

- Be direct and concrete: real names, numbers and paths. If a detail is unknown, leave a TODO instead of guessing.
- Plain words. Avoid "leverage", "delve", "seamless", "robust" and similar.
- Paragraphs by default. Use bullets only for real lists.
- No bold or italics except where truly needed, and em dashes only rarely.
- No intro fluff and no recap endings.

## Git

- Work happens on `main`.
- The user makes every commit. Never commit, stage, push, tag or open pull requests.
- Do one step, verify it, then stop and say what changed, what you checked and what to look at before committing.
- Suggest a commit message in the form `type(scope): short lowercase imperative`. Types are `feat`, `fix`, `refactor`, `docs`, `test` and `chore`. Scopes are `db`, `backend`, `auth`, `sync`, `web` and `docs`. For example `feat(sync): stream progress over sse` or `fix(db): keep completed status when a beat goal is achieved`.
