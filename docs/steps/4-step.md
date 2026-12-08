# Step 4: Auth

## Goal

Users log in with Steam OpenID and get a server-side session. Every `/api` endpoint after this step can require a logged-in user through the `AuthUser` extractor. Writes are protected by the `Origin` check. Users can list and revoke their sessions.

## Read first

- `AGENTS.md`
- `docs/ARCHITECTURE.md`, section "Auth", completely
- `docs/API.md`, "Auth and sessions"
- The handoff of step 3, `backend/src/*`, and the session routines in `db/api.sql`

## Context

This is the security-critical step. Follow the flow in ARCHITECTURE.md exactly and don't simplify the checks. A failed login check never tells the user which check failed; it logs the reason and redirects to `/?error=login`.

Steam OpenID 2.0 in short: we redirect the user to Steam with `openid.mode=checkid_setup`. Steam sends them back to our `return_to` with signed `openid.*` query parameters. We can't verify the signature ourselves without implementing OpenID associations, so we send all those parameters back to Steam with `openid.mode=check_authentication`, and Steam answers with a key-value body that contains `is_valid:true` or `is_valid:false`.

The redirect to Steam uses these parameters:

```
openid.ns=http://specs.openid.net/auth/2.0
openid.mode=checkid_setup
openid.return_to=<PUBLIC_URL>/auth/steam/callback?state=<state>
openid.realm=<PUBLIC_URL>
openid.identity=http://specs.openid.net/auth/2.0/identifier_select
openid.claimed_id=http://specs.openid.net/auth/2.0/identifier_select
```

## Tasks

1. Dependencies: `reqwest` (features `json`, `rustls-tls`, default features off), `axum-extra` (feature `cookie`), `rand`, `sha2`, `base64`, `serde_urlencoded` or `url`, `regex` (or a hand-written check for 17 digits, simpler).
2. Add `http: reqwest::Client` to `AppState`, with a 15 second timeout and a generic user agent like `kompu/0.1`.
3. `steam.rs`: `get_player_summary(http, key, steam_id) -> Result<PlayerSummary, AppError>` calling `https://api.steampowered.com/ISteamUser/GetPlayerSummaries/v2/?key=...&steamids=...`. Use `personaname` and `avatarfull`. Steam errors become `SteamUnavailable`. Step 5 adds the rest of this file.
4. `auth.rs`:
   - `new_token() -> String`: 32 bytes from `rand::rngs::OsRng`, base64url without padding.
   - `hash_token(&str) -> [u8; 32]`: SHA-256.
   - Cookie builders for `__Host-kompu_session` (Max-Age 30 days) and `__Host-kompu_login` (Max-Age 600), both `HttpOnly`, `Secure`, `SameSite=Lax`, `Path=/`, no `Domain`, and removal cookies for both.
   - `verify_openid(...)`: the checks from ARCHITECTURE.md steps 2 to 4, returning the Steam ID.
   - `AuthUser { user_id: i32, session_id: i32 }` implementing `FromRequestParts<AppState>`: read the session cookie, hash it, call `db::get_session_user`. Missing cookie or no row is `AppError::Unauthorized`.
   - `require_same_origin` middleware: for methods other than GET, HEAD and OPTIONS, compare the `Origin` header with the origin of `PUBLIC_URL` (scheme, host and port). Missing or different is `AppError::Forbidden`. Apply it to the whole router.
5. `db.rs`: `upsert_user`, `get_user`, `create_session`, `get_session_user`, `get_sessions`, `delete_session`, `delete_user_sessions`.
6. `routes/auth.rs`: `GET /auth/steam`, `GET /auth/steam/callback`, `POST /auth/logout`. Store the request's `User-Agent` on the session.
7. `routes/me.rs`: `GET /api/me` returning the user with `syncing: false` for now. Step 5 adds the auto-sync and the real `syncing` value.
8. `routes/sessions.rs`: the three sessions endpoints from API.md. Deleting the current session or all sessions also clears the cookie in the response.
9. Tests that don't need Steam:
   - `hash_token` is deterministic and 32 bytes, `new_token` gives different values.
   - The claimed ID check accepts `https://steamcommunity.com/openid/id/76561197960287930` and rejects other hosts, `http://`, 16 or 18 digits and trailing characters.
   - The `return_to` check rejects a different host or path.
   - The origin check accepts the exact origin and rejects a missing header, another port and another host.
10. Update `docs/API.md` and `docs/ARCHITECTURE.md` where the code differs.

## Acceptance

- Logging in through `http://localhost:3000/auth/steam` in Chrome or Firefox with a real Steam account ends on `/sync.html` (a 404 page is fine until step 7) with the session cookie set, and `curl` with that cookie on `/api/me` returns the user.
- The `sessions` table holds a 32-byte hash, not the token.
- `GET /api/me` without a cookie returns 401.
- `curl -X POST /auth/logout` with the cookie but without an `Origin` header returns 403. With `-H "Origin: http://localhost:3000"` it returns 204 and the cookie no longer works.
- Calling the callback URL twice with the same Steam parameters fails the second time (the `state` cookie is gone).
- Logging in from two browsers shows two sessions in `GET /api/sessions`, and `DELETE /api/sessions` logs out both.
- `cargo fmt --check`, `cargo clippy --all-targets -- -D warnings` and `cargo test` pass.

## Concepts used

- axum extractors and implementing `FromRequestParts`.
- axum middleware with `middleware::from_fn_with_state`.
- Cookies: `HttpOnly`, `Secure`, `SameSite`, the `__Host-` prefix.
- OpenID 2.0 and why we verify with `check_authentication`.
- Cryptographic randomness vs ordinary randomness, hashing tokens.
- CSRF and login CSRF, and how `SameSite`, the `Origin` check and the `state` value stop them.
- `reqwest` for outgoing HTTP calls.

## Commit message

`feat(auth): add steam openid login with server-side sessions`

## Handoff

What changed:

- New dependencies: reqwest 0.13.5, axum-extra 0.12.6 (`cookie`), rand 0.10.4, sha2 0.11.3, base64 0.23.1, url 2.5.9 and time 0.3.55. `Cargo.lock` changed a lot because reqwest pulls in rustls.
- `auth.rs`: tokens, hashing, the four cookies, `verify_openid`, `AuthUser`, `require_same_origin`, and the tests from task 9.
- `steam.rs`: `get_player_summary`.
- `db.rs`: `User` and `Session` row types and the seven functions from task 5.
- `routes/auth.rs`, `routes/me.rs`, `routes/sessions.rs`, wired in `main.rs`. `AppState` has `http`.
- `error.rs`: the `#[expect(dead_code)]` is gone, every variant is used now.
- `docs/API.md` and `docs/ARCHITECTURE.md`: auth is marked built, details below.

Differences from the plan:

- reqwest 0.13 renamed the feature `rustls-tls` to `rustls`, and `.form()` is behind its own `form` feature. Features used: `json`, `rustls`, `form`.
- rand 0.10 renamed `OsRng` to `rand::rngs::SysRng`. `new_token` returns `Result` so an RNG failure becomes a 500 instead of a panic.
- `time` is a direct dependency because `Cookie::set_max_age` takes a `time::Duration`. `serde_urlencoded` and `regex` aren't used: `url` builds the Steam URLs and parses origins, the 17-digit check is hand-written, and the callback query is read with `Query<HashMap<String, String>>`.
- Redirects are 303 (`Redirect::to`), not 302. Browsers follow both the same way for GET.
- Stricter checks than ARCHITECTURE.md had: `openid.return_to` must equal `<PUBLIC_URL>/auth/steam/callback?state=<state>` exactly instead of only starting with the callback URL, `openid.mode` must be `id_res`, and `openid.signed` must list `op_endpoint`, `claimed_id`, `return_to` and `response_nonce`. With only a prefix check, a leaked callback URL could be replayed together with an attacker's own login cookie. ARCHITECTURE.md describes the new checks.
- A failure after the OpenID checks (Steam profile, DB) also redirects to `/?error=login` and logs the error, instead of returning a JSON error to a browser navigation.
- `api_get_user` returns no row instead of raising `P0002`, so `db::get_user` turns that into `AppError::NotFound` itself.
- Removal cookies are always sent with `Secure` and `Path=/`, since a browser ignores a `__Host-` removal without them.

How it was checked: `cargo fmt --check`, `cargo clippy --all-targets -- -D warnings` and `cargo test` (5 tests) pass. With the server running: `/auth/steam` returns 303 to Steam with the expected parameters and sets `__Host-kompu_login` with `Max-Age=600`; `/api/me` without a cookie is 401; the callback without the login cookie, and with forged parameters (Steam answered `is_valid:false`), both redirect to `/?error=login` and log the reason. For the session endpoints a temporary user and sessions were created with `api_upsert_user` and `api_create_session` in psql, then deleted: `/api/me` returned the user with `syncing: false`, `/api/sessions` listed two sessions with one `is_current`, logout without `Origin` or with port 3001 was 403 and with the right `Origin` 204 with a removal cookie, after which the token gave 401. Deleting another session by id and `DELETE /api/sessions` both worked, an unknown id gave 404, and `token_hash` is 32 bytes.

Not checked yet, needs the owner with a real Steam account in Chrome or Firefox: the full login ending on `/sync.html`, calling the callback URL twice, and two browsers in `GET /api/sessions`.

For the next steps:

- Step 5 adds the rest of `steam.rs`. Use `err.without_url()` on reqwest errors from Web API calls, because the URL contains the API key. `steam_error` there already does that wrapping.
- `routes/me.rs` returns `syncing: false`; step 5 replaces it and adds the auto-sync.
- `TraceLayer` logs the full callback URI including the `openid.*` parameters and the `state`. Both are single use, so it was left as is.
- The step 1 TODO about the connection `TimeZone` is still open.
