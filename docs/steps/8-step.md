# Step 8: Frontend: game page, goals, dashboard, sessions

## Goal

The rest of the UI: a game page with status, achievements, notes and goals, a goals overview, the dashboard and the sessions page.

## Read first

- `AGENTS.md`
- `docs/API.md`
- The handoff of step 7, and `web/api.js`, `web/nav.js`

## Context

Reuse `api.js` and `nav.js`. There is no CSS (an owner decision in step 7): use plain HTML elements and browser default styles, and set image sizes with `width` and `height` attributes. Charts are plain HTML: `<meter>` or `<progress>` elements with a label and the number, or a `<table>`.

## Tasks

1. `web/game.html` + `game.js` (`?entry=<id>`):
   - Header: poster, title, developer, release date, genres, platforms, hours, last played.
   - Status: a `<select>` with the five statuses. On change PATCH and show the server's error (for example completing with locked achievements) without changing the select.
   - Achievements: unlocked count and percent, a list with the icon (`icon_url` when unlocked, `icon_gray_url` when locked), name, description and unlock date. Hidden locked achievements show "Hidden achievement" until unlocked.
   - Notes: a textarea to add a note, the list newest first with created and edited times, edit in place and delete with a confirmation done in the page (no `confirm()` dialog).
   - Goals: a form with goal type and title (title required for `custom`, shown as optional otherwise), the list with status, and complete and drop buttons on active goals.
   - A 404 from `/api/library/<id>` shows "Game not found" with a link to the library.
2. `web/goals.html` + `goals.js`: all goals grouped by `active`, `achieved` and `dropped`. Each shows the game title (linking to the game page), type, title, achievement progress for `complete` goals, and complete and drop buttons for active goals.
3. `web/dashboard.html` + `dashboard.js`: the totals as a list or table, games by status as bars, hours by genre as horizontal bars (top 10), goals achieved per month as bars, and while `metadata.games_with_metadata < metadata.games_total` a line saying genre data is still loading (x of y).
4. `web/sessions.html` + `sessions.js`: the session list with user agent, created and last seen times, a "this device" marker, "Log out" per session and "Log out everywhere". Logging out the current session or everywhere returns to `/`.
5. Add the new pages to the header in `nav.js`.
6. Update `docs/ARCHITECTURE.md` "Frontend" to match.

## Acceptance

- Everything from the step 6 acceptance list can be done from the UI instead of curl.
- No CSP violations in the console on any page.
- Notes and goal titles containing HTML render as plain text.
- A goal completed on the game page shows as achieved on the goals page and counts on the dashboard.
- Logging out a session from another browser makes that browser's next request go to the login page.

## Concepts used

- Building forms and handling `submit` events without page reloads.
- Rendering lists from JSON and re-rendering after a change.
- Showing server validation errors in the UI.
- Simple bar charts with `<meter>` and `<progress>`.

## Commit message

`feat(web): add game, goals, dashboard and sessions pages`

## Handoff

What changed:

- `web/game.html` + `game.js`, `web/goals.html` + `goals.js`, `web/dashboard.html` + `dashboard.js`, `web/sessions.html` + `sessions.js`. `nav.js` already linked all four pages in step 7, so task 5 needed no change.
- `backend/src/main.rs`: the CSP `img-src` now also allows `https://steamcdn-a.akamaihd.net`. `GetSchemaForGame` returns achievement icon URLs on that host (the dev DB had them stored that way), and the old CSP blocked every icon. The host answers 200 with the image directly. `docs/ARCHITECTURE.md` shows the new header.
- `docs/ARCHITECTURE.md`: the "Frontend" section describes the new pages.

Differences from the plan and choices the step didn't spell out:

- The status `<select>` goes back to the saved status as soon as it changes and only moves after the server answers, so a failed PATCH leaves it as it was.
- Notes keep line breaks by splitting the text into lines with `<br>` between them, because there is no CSS for `white-space`.
- Achievements are sorted in the page: unlocked first, newest unlock on top, then locked. An unlocked achievement without a date shows "(unlocked)". A game with no achievements shows "This game has no achievements, or they haven't been loaded yet.", because the API can't tell the two apart.
- A 400 for a non-number `?entry=` (axum's plain-text answer) also shows "Game not found".
- A custom goal without a title is blocked by the browser (`required`), the server's 422 is not reached. A note of only spaces reaches the server and its 422 message shows under the form.
- The dashboard uses `<meter>` in tables for all three bar charts. The `complete` goal progress on the goals page is a `<progress>`. The game page lists goals as text only (`1/3 achievements`), without a bar.
- The textareas have `maxlength="10000"`, which the browser counts in UTF-16 units, while the server counts characters. A note with many emoji can hit the browser limit before the server one. Left as is.
- The game, goals and dashboard pages reload their data on `kompu:synced`. The sessions page doesn't.

How it was checked: `node --check` passes for every JS file. `cargo fmt --check`, `cargo clippy --all-targets -- -D warnings` and `cargo test` (20 tests) pass. The DB didn't change. A second server was started on port 3001 (`PUBLIC_URL` and `BIND_ADDR` set in the environment) so the owner's server on 3000 stayed untouched. A temporary user with two sessions and two fake games (app IDs 999999991 and 999999992, the second titled `<img src=x onerror=alert(1)>`), a genre and three achievements (one unlocked, one hidden) was created in psql and deleted after. A Node script drove headless Chrome over the DevTools protocol and recorded console messages, CSP reports and dialogs:

- No CSP violations on any of the four pages. The only console errors are the expected 4xx answers and `/favicon.ico`. No dialog opened.
- Game page: details, achievement icons load (color for unlocked, gray for locked), the hidden locked one shows "Hidden achievement". Setting `completed` shows "Cannot mark game ... completed: user has unlocked 1 of 3 achievements" and the select stays on `backlog`. `playing` works.
- Notes: add (two, newest first, line breaks kept), delete with the in-page Yes/No, edit in place with the edited time shown. A note `<b>first</b>` and a goal title `<script>x</script> ...` render as text.
- Goals: `custom`, `beat` and `complete` added. Completing `beat` set the select to `beaten`. Completing `complete` with locked achievements shows the 422 message. Dropping `custom` works. The goals page shows them in the three groups with the progress bar, and the dashboard counts the achieved goal under 2026-12.
- Dashboard: totals, status bars, the genre bar and "Genre data is still loading (1 of 2 games)".
- Game `999999` and `abc` show "Game not found". The fake game's poster and header both fail and the image is hidden.
- Sessions: "This device" marker. Logging out session B from session A removes it from the list, and B's next `GET /api/me` is 401. Logging out the current session and "Log out everywhere" both go to `/`.
- At 390 px wide none of the pages scrolls sideways. The server log has no session token.

Not checked yet, needs the owner in Chrome or Firefox:

- The pages with a real synced library (real icons on `steamcdn-a.akamaihd.net` were checked, but from one stored URL), and in Firefox.
- The "other browser" check in two real browsers. It was checked with curl as the second browser.
- Restart the server on port 3000 so it sends the new CSP, otherwise the achievement icons stay blocked.

For the next step:

- The step 1 TODO about the connection `TimeZone` (goals per month) and the step 6 TODO about length checks in the DB are still open.
- If Steam ever returns icons on another host, the CSP needs that host too.
