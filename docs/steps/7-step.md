# Step 7: Frontend: shared JS, login, sync progress, library

## Goal

A user can open `http://localhost:3000`, log in with Steam, watch the first sync on a progress page, and browse their library by status.

## Read first

- `AGENTS.md`, especially the `textContent` and CSP rules
- `docs/ARCHITECTURE.md`, "Frontend" and the CSP under "Auth"
- `docs/API.md`, completely
- The handoffs of steps 4 to 6

## Context

The frontend is temporary, so aim for clear and working, not pretty. No build step, no frameworks, no CDN, no inline scripts in HTML (the CSP blocks them). No CSS at all, the owner decided on plain HTML and JS with browser default styles. Image sizes come from `width` and `height` attributes.

Write user-provided strings into the page only with `textContent` or by creating elements. Never `innerHTML` with data from the API, including game titles.

## Tasks

1. No stylesheet. Use plain HTML elements: `<nav>` with links, `<ul>` for lists, `<strong>` for the current tab and messages, `<progress>` for progress.
2. `web/api.js`: `api(path, {method, body})` wrapping `fetch` with `credentials: "same-origin"` and JSON headers. On 401 it redirects to `/`. On another error it throws an `Error` with the server's `message`. Expose it as a global `kompu.api` (no modules needed, but ES modules with `<script type="module">` are fine too).
3. `web/nav.js`: renders the header into `<header id="nav">` on every logged-in page: links to Library, Goals, Dashboard, Sessions, the user's avatar and name from `/api/me`, a "Sync now" button (POST `/api/sync`, ignore 409), a small "syncing" badge driven by an `EventSource` on `/api/sync/events`, and Log out (POST `/auth/logout`, then go to `/`).
4. `web/index.html` + `index.js`: if `/api/me` succeeds, go to `/library.html`. Otherwise show the name, one line about what kompu does, and a "Sign in through Steam" link to `/auth/steam`. Show a short message when the URL has `?error=login`.
5. `web/sync.html` + `sync.js`: open the `EventSource` first, then POST `/api/sync` (409 is fine, a run is already active). Show the phase, `done / total` and a progress bar. On `done` go to `/library.html`. On `failed` show the message and a retry button. The private-profile message must tell the user where to change it in Steam (Profile, Edit Profile, Privacy Settings, Game details: Public).
6. `web/library.html` + `library.js`: status tabs (all and the five statuses) using `?status=`, a list of games with poster (fall back to `poster_fallback_url`, then to the title, using an `error` event listener on the image), title, hours and status. A card links to `/game.html?entry=<entry_id>`. Show an empty state when there are no games.
7. Update `docs/ARCHITECTURE.md` "Frontend" to match what was built.

## Acceptance

- In Chrome or Firefox: first login goes through the sync page to the library. A second login goes straight to the library.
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
- `width` and `height` attributes on images, and the `hidden` attribute.

## Commit message

`feat(web): add login, sync progress and library pages`

## Handoff

What changed:

- `web/api.js`, `web/nav.js`, `web/index.html` + `index.js` (replaces the placeholder), `web/sync.html` + `sync.js`, `web/library.html` + `library.js`.
- `backend/src/steam.rs`: the private library message now says where to change it: "In Steam, open your Profile, then Edit Profile, Privacy Settings, and set Game details to Public." The message comes from the backend as the `failed` event, so the text lives there and not in `sync.js`.
- `docs/ARCHITECTURE.md`: the "Frontend" section describes what was built.

Differences from the plan and choices the step didn't spell out:

- No CSS, decided by the owner during the step: the pages use plain HTML and browser default styles. `PLAN.md` (stack decision), `AGENTS.md`, this step and step 8 were changed to match. The library is a `<ul>` with a 100x150 poster per game instead of a card grid, the current tab is a `<strong>` instead of a link, the sync page shows a `<progress>` bar and text instead of a spinner, and the "syncing" badge is a `<strong>` in the header. The CSP still allows `style-src 'self'`. It is unused now but does no harm.
- `index.js` uses plain `fetch` for `/api/me`, because `kompu.api` redirects a 401 to `/`, which would loop on the login page. A logged-in user who never synced goes to `/sync.html` instead of `/library.html`.
- `sync.js` sends the POST when the first `state` event arrives and skips it when `running` is already true. This makes sure the stream is subscribed before the run starts. "Try again" reloads the page.
- The header image fallback drops the `height` attribute so the 460x215 image keeps its ratio. When both images fail, the image is removed and only the title link stays.
- `api.js` puts the HTTP code on the error as `err.status`, so callers can ignore a 409.
- Logout goes to `/` with a normal navigation, not `location.replace`, so the back button returns to the library page. `nav.js` reloads a page restored from the back-forward cache, and the reload gets a 401 and goes to `/`.
- After a `done` event `nav.js` fires `kompu:synced` on `document`, and `library.js` reloads the list, so "Sync now" shows new games without a manual reload.
- An unknown `?status=` shows all games instead of the 422 from the API.
- The header links to Goals, Dashboard and Sessions, and the games link to `game.html`. Those pages 404 until step 8.

How it was checked: `cargo fmt --check`, `cargo clippy --all-targets -- -D warnings` and `cargo test` (18 tests) pass, and `node --check` passes for every JS file. The DB didn't change. With the server running, a temporary user with a session and three games (Portal 2, Portal renamed to `<img src=x onerror=alert(1)>`, and a fake app ID 999999990), marked as synced, was created in psql and deleted after. A small Node script drove headless Chrome (run again after CSS was removed) over the DevTools protocol with the session cookie set and recorded console messages and dialogs:

- No CSP violations on `/`, `/sync.html` and `/library.html`. The only console errors are the expected 401s, and a 404 for `/favicon.ico` on the login page.
- Logged out, `/?error=login` shows the login box and the error line, and `/library.html` goes to `/`. Logged in, `/` goes to `/library.html`.
- The library shows the three games. The renamed game shows its title as text, no dialog opened and no element was injected. The Portal 2 poster loads. The fake app ID fails both images and shows only the title, with no empty line left.
- `?status=backlog` shows only the backlog game with its tab marked, `?status=dropped` shows "No dropped games.". At 390 px wide the page has no horizontal scroll.
- "Sync now" shows the badge. With the fake Steam ID, Steam answers 400 and the badge shows that message. `/sync.html` shows the same message with "Try again".
- Log out goes to `/`. Back goes to `/library.html`, which gets 401 and goes to `/` with no games shown.
- The server log has no session token.

Not checked yet, needs the owner with a real Steam account in Chrome or Firefox:

- The first login through the sync page to the library, with real progress events, and a second login going straight to the library.
- The badge disappearing after a successful `done` (only the `failed` path was seen).
- A real game without a 600x900 poster showing `header.jpg`. The code path runs, but no test game had a header image without a poster.
- The pages in Firefox. Only headless Chrome was used.
- The private library message on a real private profile.

For the next step:

- Use `kompu.api` for every call and check `err.status` when one code is expected (409, 404).
- `nav.js` calls `/api/me` once per page. Don't call it again on the page, because `/api/me` starts a sync while the user has never synced successfully (see the step 5 handoff).
- There is no CSS. Use plain elements and set image sizes with `width` and `height` attributes. Messages are shown in `<strong>` or `<p>` elements toggled with `hidden`.
- The step 1 TODO about the connection `TimeZone` is still open.
