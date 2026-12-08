# Plan

The general plan for building kompu. Agents read this for context before working on a step in `docs/steps/`.

## Product

A user opens kompu and logs in with Steam. On the first login their library, playtime and achievements are imported while a progress bar shows how far it is. Game metadata (developer, genres, platforms, release date) keeps loading in the background after that.

They can then:

- Browse their library by status (`backlog`, `playing`, `beaten`, `completed`, `dropped`) and change a game's status.
- Open a game page with its poster, achievements (with icons), notes and goals.
- Write notes about play sessions, for example where they stopped in a guide, and edit or delete them later.
- Set goals for a game with no deadline: `beat`, `complete` (all achievements), or `custom` with their own title, as many per game as they want. Goals are achieved or dropped by hand. `complete` goals are also achieved automatically when sync sees 100%.
- See a dashboard: counts by status, hours, achievement percent, hours by genre, goals achieved per month.
- See their active sessions and log out one or all of them.

Sync with Steam runs on first login, from a "Sync now" button, and on app load when the last sync is more than an hour old.

No deadlines on goals is a design choice, not a missing feature.

## Decisions

These are settled. Don't re-decide them in a step; if one turns out wrong, stop and ask.

- Stack: PostgreSQL 17, Rust backend with axum, sqlx (runtime queries), reqwest, tokio. Frontend is temporary plain HTML and vanilla JS, with no CSS: browser default styles only.
- The DB owns invariants and state transitions, the backend owns auth, Steam I/O, sync orchestration, validation and HTTP. See [ARCHITECTURE.md](ARCHITECTURE.md#the-dbbackend-split).
- The backend writes only through `api_*` routines. Ownership is a `user_id` filter inside each routine that raises `P0002`.
- Auth is Steam OpenID 2.0 with server-side sessions: hashed random token in the `sessions` table, `__Host-` HttpOnly Secure SameSite=Lax cookie, 7 days idle and 30 days absolute expiry, `Origin` check on writes, strict CSP, login `state` cookie. No JWT.
- Sync progress is in memory (`tokio::sync::broadcast`) and streamed over SSE. There is no `sync_runs` table. `users.steam_synced_at` is the only durable sync marker and is set only after a fully successful run.
- Incremental sync: playtime for every game on every run, achievements only for new games with playtime and games played since the last sync, metadata only where `games.metadata_synced_at` is null.
- Images are not stored, only their URLs or paths: achievement icon URLs, and the poster and header paths from `IStoreBrowseService/GetItems`, because newer apps keep images in hash folders. Without a stored path the poster URL is built from `steam_app_id`.
- Error handling maps SQLSTATE codes to HTTP in `error.rs`. Not-yours is 404.
- No migration files yet. Edit `schema.sql` and `api.sql` in place and reset. `reset.sh` stays as it is.
- Runs locally on `http://localhost:3000`. Config in `.env`, documented in `.env.example`.
- Statuses and goal types stay English in the DB.

## Steps

Each step is one agent session. Steps 1 and 2 need only PostgreSQL. Step 3 needs steps 1 and 2. Steps 5 and 6 both need step 4 but not each other. Step 7 needs 4 to 6, step 8 needs 7.

- [x] [Step 1](steps/1-step.md): DB for ownership, sessions, custom goals, note edits, achievement icons
- [x] [Step 2](steps/2-step.md): DB for the Steam import, auto-status and incremental sync
- [x] [Step 3](steps/3-step.md): Backend skeleton: crate, config, pool, errors, security headers, static files, health
- [x] [Step 4](steps/4-step.md): Auth: Steam OpenID, sessions, `AuthUser`, `Origin` check, `/api/me`, sessions endpoints
- [x] [Step 5](steps/5-step.md): Steam client and sync: library, achievements, SSE, metadata worker
- [x] [Step 6](steps/6-step.md): Library, notes, goals and dashboard endpoints
- [x] [Step 7](steps/7-step.md): Frontend: shared JS, login, sync progress, library
- [x] [Step 8](steps/8-step.md): Frontend: game page, goals, dashboard, sessions
- [x] [Step 9](steps/9-step.md): End-to-end pass with a real Steam account, README, docs refresh

## Deferred

Not part of the first version. Keep these out of the steps above.

- i18n with English, Russian and Japanese. English because it's the most common language, Japanese because kompu comes from コンプリート, Russian because teka comes from библиотека. Statuses stay English in the DB, only labels are translated, with a language switcher that remembers the choice.
- A landing page with the project philosophy and some interesting facts.
- A design direction (palette, typeface, layout) and a real frontend to replace `web/`.
- Branding: show "kompu" everywhere, with "teka" as a subscript only in the full name.
- Migration files instead of editing the schema in place.
- Backend and frontend tests beyond what the steps ask for.
- Handling games removed from a Steam library (refunds). They currently stay in kompu.
- Deployment, HTTPS and a real domain. `PUBLIC_URL` and the cookie flags are already ready for it.
- Device-bound sessions (DBSC) once browsers support them widely.
- README screenshots.
- Length checks in the DB (`char_length` on notes, 10000, and goal titles, 200). Today only the handlers check them (step 6).
- Steam parser fixtures saved from real responses. Most of `backend/fixtures/steam/` was written by hand after Steam's documented shapes.
