# Step 7: Frontend: shared JS and CSS, login, sync spinner, library

## Goal

A user can open `http://localhost:3000`, log in with Steam, watch the first sync on a spinner page, and browse their library by status.

## Read first

- `AGENTS.md`, especially the `textContent` and CSP rules
- `docs/ARCHITECTURE.md`, "Frontend" and the CSP under "Auth"
- `docs/API.md`, completely
- The handoffs of steps 4 to 6

## Context

The frontend is temporary, so aim for clear and working, not pretty. No build step, no frameworks, no CDN, no inline scripts or styles in HTML (the CSP blocks them). One shared stylesheet with a small set of CSS variables, readable on desktop and phone widths, light and dark via `prefers-color-scheme`.

Write user-provided strings into the page only with `textContent` or by creating elements. Never `innerHTML` with data from the API, including game titles.

## Tasks

1. `web/style.css`: variables, base layout, header, buttons, forms, a card grid for the library, status chips, the spinner, a progress bar.
2. `web/api.js`: `api(path, {method, body})` wrapping `fetch` with `credentials: "same-origin"` and JSON headers. On 401 it redirects to `/`. On another error it throws an `Error` with the server's `message`. Expose it as a global `kompu.api` (no modules needed, but ES modules with `<script type="module">` are fine too).
3. `web/nav.js`: renders the header into `<header id="nav">` on every logged-in page: links to Library, Goals, Dashboard, Sessions, the user's avatar and name from `/api/me`, a "Sync now" button (POST `/api/sync`, ignore 409), a small "syncing" badge driven by an `EventSource` on `/api/sync/events`, and Log out (POST `/auth/logout`, then go to `/`).
4. `web/index.html` + `index.js`: if `/api/me` succeeds, go to `/library.html`. Otherwise show the name, one line about what kompu does, and a "Sign in through Steam" link to `/auth/steam`. Show a short message when the URL has `?error=login`.
5. `web/sync.html` + `sync.js`: open the `EventSource` first, then POST `/api/sync` (409 is fine, a run is already active). Show the phase, `done / total` and a progress bar. On `done` go to `/library.html`. On `failed` show the message and a retry button. The private-profile message must tell the user where to change it in Steam (Profile, Edit Profile, Privacy Settings, Game details: Public).
6. `web/library.html` + `library.js`: status tabs (all and the five statuses) using `?status=`, a grid of cards with poster (fall back to `poster_fallback_url`, then to the title, using an `error` event listener on the image), title, hours and status. A card links to `/game.html?entry=<entry_id>`. Show an empty state when there are no games.
7. Update `docs/ARCHITECTURE.md` "Frontend" to match what was built.

## Acceptance

- In Chrome or Firefox: first login goes through the spinner to the library. A second login goes straight to the library.
- Status tabs filter correctly and posters load. A game without a 600x900 poster shows the header image or the title.
- The browser console shows no CSP violations on any page.
- A game renamed in the DB to `<img src=x onerror=alert(1)>` (by hand, for testing) shows as plain text.
- "Sync now" shows the badge while syncing and it disappears after `done`.
- Log out returns to the login page, and the back button doesn't show library data (the API returns 401).

## Concepts used

- `fetch`, `async`/`await` in the browser, `URLSearchParams`.
- `EventSource` for SSE.
- DOM creation with `document.createElement` and `textContent`.
- Content Security Policy and why inline scripts are blocked.
- CSS variables and `prefers-color-scheme`.

## Commit message

`feat(web): add login, sync progress and library pages`

## Handoff

To be filled in by the agent that finishes this step.
