# Step 8: Frontend: game page, goals, dashboard, sessions

## Goal

The rest of the UI: a game page with status, achievements, notes and goals, a goals overview, the dashboard and the sessions page.

## Read first

- `AGENTS.md`
- `docs/API.md`
- The handoff of step 7, and `web/api.js`, `web/nav.js`, `web/style.css`

## Context

Reuse `api.js`, `nav.js` and the existing CSS. Add to `style.css` instead of creating new stylesheets. Charts are plain HTML: bars are elements whose width is set from JS with `element.style.width` (allowed by the CSP, unlike a `style` attribute in HTML), or `<meter>` and `<progress>` elements.

## Tasks

1. `web/game.html` + `game.js` (`?entry=<id>`):
   - Header: poster, title, developer, release date, genres, platforms, hours, last played.
   - Status: a `<select>` with the five statuses. On change PATCH and show the server's error (for example completing with locked achievements) without changing the select.
   - Achievements: unlocked count and percent, a list with the icon (`icon_url` when unlocked, `icon_gray_url` when locked), name, description and unlock date. Hidden locked achievements show "Hidden achievement" until unlocked.
   - Notes: a textarea to add a note, the list newest first with created and edited times, edit in place and delete with a confirmation done in the page (no `confirm()` dialog).
   - Goals: a form with goal type and title (title required for `custom`, shown as optional otherwise), the list with status, and complete and drop buttons on active goals.
   - A 404 from `/api/library/<id>` shows "Game not found" with a link to the library.
2. `web/goals.html` + `goals.js`: all goals grouped by `active`, `achieved` and `dropped`. Each shows the game title (linking to the game page), type, title, achievement progress for `complete` goals, and complete and drop buttons for active goals.
3. `web/dashboard.html` + `dashboard.js`: the totals as number tiles, games by status as bars, hours by genre as horizontal bars (top 10), goals achieved per month as bars, and while `metadata.games_with_metadata < metadata.games_total` a line saying genre data is still loading (x of y).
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
- Simple bar charts with DOM elements.

## Commit message

`feat(web): add game, goals, dashboard and sessions pages`

## Handoff

To be filled in by the agent that finishes this step.
