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

To be filled in by the agent that finishes this step.
