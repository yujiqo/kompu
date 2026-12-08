<div align="center">

<img src="logo/kompu_logo.png" width="160" alt="kompu logo">

# kompu<sub>teka</sub>

_a backlog tracker for your steam library._

[![PostgreSQL 17](https://img.shields.io/badge/PostgreSQL-17-AEC6FB?style=for-the-badge&logo=postgresql&logoColor=1e1e2e)](https://www.postgresql.org)
[![Rust stable](https://img.shields.io/badge/Rust-stable-F9C8E4?style=for-the-badge&logo=rust&logoColor=1e1e2e)](https://www.rust-lang.org)
[![Steam](https://img.shields.io/badge/Steam-login%20·%20sync-E0B4FC?style=for-the-badge&logo=steam&logoColor=1e1e2e)](https://steamcommunity.com/dev)

![backend](https://img.shields.io/badge/backend-axum%20·%20sqlx-1e1e2e?style=flat-square)
![frontend](https://img.shields.io/badge/frontend-plain%20html%20·%20no%20css-1e1e2e?style=flat-square)

</div>

kompu (full name kompu<sub>teka</sub>) is a backlog tracker for Steam games. you log in with Steam, your library, playtime and
achievements get imported, and then you can sort games by status, keep notes while playing, set goals and look statistics in dashboard.

## Docs

- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md): how it works. components, auth, sync, the frontend
- [docs/API.md](docs/API.md): every HTTP endpoint with the DB routine it calls, its input and output
- [docs/DATABASE.md](docs/DATABASE.md): tables, key rules, views, `api_*` routines, reset, tests and backups
