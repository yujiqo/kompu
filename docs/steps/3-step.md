# Step 3: Backend skeleton

## Goal

A Rust crate in `backend/` that starts, reads config, connects to PostgreSQL, serves `web/` as static files with the security headers, maps errors to JSON, and answers `GET /api/health`. No auth and no Steam yet.

## Read first

- `AGENTS.md`
- `docs/ARCHITECTURE.md`, sections "Backend", "Errors" and the headers under "Auth"
- `docs/API.md`, "Conventions" and "Health"
- The handoffs of steps 1 and 2

## Context

The owner knows basic Rust syntax but not async or web frameworks yet. Keep the code plain and easy to follow: no traits, macros or generic helpers unless axum requires them. Every later step adds files to this crate, so the layout set here should match the module table in ARCHITECTURE.md, but only create the files this step uses.

## Tasks

1. `cargo new backend --name kompu`. Add dependencies with `cargo add`, latest stable versions:
   - `tokio` (features `full`)
   - `axum`
   - `tower-http` (features `fs`, `trace`, `set-header`)
   - `sqlx` (features `runtime-tokio`, `postgres`, `chrono`, `json`, `rust_decimal`)
   - `rust_decimal` (feature `serde-float`), `chrono` (feature `serde`)
   - `serde` (feature `derive`), `serde_json`
   - `dotenvy`, `tracing`, `tracing-subscriber` (feature `env-filter`), `thiserror`
2. `config.rs`: `Config { database_url, steam_api_key, public_url, bind_addr }` read from the environment after `dotenvy::dotenv()`. A missing variable fails startup with a clear message naming it. `public_url` is stored without a trailing slash. The Steam key is never printed, including in `Debug`.
3. `error.rs`: `AppError` with variants for `Unauthorized`, `Forbidden`, `NotFound`, `Invalid(String)`, `Conflict(String)`, `SteamUnavailable(String)`, `Internal(String)`, and `From<sqlx::Error>` that maps SQLSTATE codes as in the ARCHITECTURE.md table. Implement `IntoResponse` producing `{"error": {"code", "message"}}`. For a DB error mapped to 4xx, the message is the DB's message. For 500, log the details with `tracing::error!` and return a generic message.
4. `db.rs`: `pub async fn health(pool: &PgPool) -> Result<(), AppError>` running `SELECT 1`. Later steps add one function per routine here.
5. `main.rs`:
   - Init tracing from `RUST_LOG`.
   - Create a `PgPool` with max 10 connections and fail fast if the DB is unreachable.
   - `AppState { pool, config: Arc<Config> }` as `#[derive(Clone)]`. Steps 4 and 5 add `http` and `sync`.
   - Router: `/api/health` and a fallback `ServeDir` for `../web` relative to the crate. Make the web directory path configurable with an optional `WEB_DIR` variable that defaults to `../web`, and add it to `.env.example`.
   - A layer that sets the three security headers from ARCHITECTURE.md on every response, using `tower_http::set_header::SetResponseHeaderLayer::overriding`.
   - `TraceLayer` for request logging.
   - Graceful shutdown on Ctrl-C.
6. `web/index.html`: a placeholder page that says kompu, so static serving can be checked. Step 7 replaces it.
7. A unit test in `error.rs` that checks the SQLSTATE mapping for `P0002`, `23514`, `23505` and an unknown code. Build the `sqlx::Error` with a small fake `DatabaseError` implementation, or extract the mapping into a function `status_for_sqlstate(code: &str) -> StatusCode` and test that instead (simpler, prefer it).
8. Update `docs/ARCHITECTURE.md`: mark the backend skeleton as built and correct anything that came out different.

## Acceptance

- `cd backend && cargo run` starts and logs the bind address.
- `curl -i localhost:3000/api/health` returns 200 `{"ok":true}` with the CSP, `X-Content-Type-Options` and `Referrer-Policy` headers.
- `curl -i localhost:3000/` returns the placeholder page with the same headers.
- With PostgreSQL stopped, `cargo run` exits with a readable error.
- `cargo fmt --check`, `cargo clippy --all-targets -- -D warnings` and `cargo test` pass.

## Concepts used

- Cargo, crates and features.
- `async fn`, `.await` and the tokio runtime (`#[tokio::main]`).
- axum `Router`, handlers, `State` extractor, `Json`, `IntoResponse`.
- tower layers (middleware).
- `Result<T, E>`, the `?` operator and `From` conversions for errors.
- `Arc` for sharing read-only data between tasks.
- `serde` derive for JSON.

## Commit message

`feat(backend): add axum skeleton with config, errors and health check`

## Handoff

To be filled in by the agent that finishes this step.
