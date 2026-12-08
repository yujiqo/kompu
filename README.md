# kompu

kompu (full name komputeka) is a backlog tracker for Steam games. you log in with Steam, your library, playtime and achievements get imported, and then you can sort games by status, keep notes while playing, set goals without deadlines and look at a dashboard.

it runs locally on `http://localhost:3000`.

## stack

- PostgreSQL 17: tables, invariants, state changes and every aggregation (`db/`)
- Rust backend with axum, sqlx, reqwest and tokio: Steam login, sync, HTTP API (`backend/`)
- a temporary frontend in plain HTML and JS, no CSS, served by the backend (`web/`)

## requirements

- PostgreSQL 17 (`psql`, and `initdb`/`pg_ctl` if you use the scripts below)
- Rust stable
- a Steam Web API key from https://steamcommunity.com/dev/apikey
- Chrome or Firefox. the session cookie is `__Host-` and `Secure`, and Safari doesn't treat `http://localhost` as secure

## setup

1. copy `.env.example` to `.env` and put your Steam API key in `STEAM_API_KEY`.
2. start PostgreSQL. `./scripts/db-start.sh` runs a local one with its data in `.pgdata/`, `./scripts/db-stop.sh` stops it.
3. create the database with `./db/reset.sh`. it drops everything that's there, so only run it against your local dev database.
4. start the backend in `backend/`, so the default `WEB_DIR=../web` works:

```sh
cd backend && cargo run
```

5. open `http://localhost:3000` and log in with Steam.

`.env.example` uses `127.0.0.1` in `DATABASE_URL`. on some machines connections to `localhost` hang because IPv6 loopback is dropped.

## checks

```sh
./db/reset.sh
PGPASSWORD=kompu_pass psql -X -w -h localhost -U kompu -d kompu \
  -v ON_ERROR_STOP=1 -f db/test.sql
cd backend && cargo fmt --check
cd backend && cargo clippy --all-targets -- -D warnings
cd backend && cargo test
```

`db/test.sql` runs in a transaction and rolls back, so it doesn't change your data.

## docs

everything else is in [docs/](docs/): [ARCHITECTURE.md](docs/ARCHITECTURE.md) for how it works, [API.md](docs/API.md) for the endpoints, [DATABASE.md](docs/DATABASE.md) for the tables and routines, [PLAN.md](docs/PLAN.md) for decisions and what's deferred. [AGENTS.md](AGENTS.md) is for AI coding agents.
