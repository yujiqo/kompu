mod auth;
mod config;
mod db;
mod error;
mod routes;
mod steam;
mod sync;

use std::sync::Arc;
use std::time::Duration;

use axum::Router;
use axum::http::{HeaderValue, header};
use axum::middleware;
use axum::routing::{delete, get, patch, post};
use sqlx::PgPool;
use sqlx::postgres::PgPoolOptions;
use tower_http::services::ServeDir;
use tower_http::set_header::SetResponseHeaderLayer;
use tower_http::trace::{DefaultMakeSpan, DefaultOnResponse, TraceLayer};
use tracing::Level;
use tracing_subscriber::EnvFilter;

use crate::config::Config;
use crate::sync::SyncHub;

// achievement icon URLs from GetSchemaForGame point at steamcdn-a.akamaihd.net
const CSP: &str = "default-src 'self'; script-src 'self'; style-src 'self'; \
    img-src 'self' https://*.steamstatic.com https://steamcdn-a.akamaihd.net; \
    connect-src 'self'; object-src 'none'; base-uri 'none'; frame-ancestors 'none'";

#[derive(Clone)]
pub struct AppState {
    pub pool: PgPool,
    pub config: Arc<Config>,
    pub http: reqwest::Client,
    pub sync: SyncHub,
}

#[tokio::main]
async fn main() {
    // before tracing, so RUST_LOG from .env is used. a missing .env is fine,
    // the variables can come from the real environment
    dotenvy::dotenv().ok();

    tracing_subscriber::fmt()
        .with_env_filter(EnvFilter::from_default_env())
        .init();

    let config = match Config::from_env() {
        Ok(config) => config,
        Err(err) => {
            eprintln!("config error: {err}");
            std::process::exit(1);
        }
    };

    let pool = match PgPoolOptions::new()
        .max_connections(10)
        .acquire_timeout(Duration::from_secs(5))
        .connect(&config.database_url)
        .await
    {
        Ok(pool) => pool,
        Err(err) => {
            eprintln!("can't connect to the database, is PostgreSQL running? {err}");
            std::process::exit(1);
        }
    };

    let listener = match tokio::net::TcpListener::bind(&config.bind_addr).await {
        Ok(listener) => listener,
        Err(err) => {
            eprintln!("can't bind {}: {err}", config.bind_addr);
            std::process::exit(1);
        }
    };

    let http = match reqwest::Client::builder()
        .timeout(Duration::from_secs(15))
        .user_agent("kompu/0.1")
        .build()
    {
        Ok(http) => http,
        Err(err) => {
            eprintln!("can't create the http client: {err}");
            std::process::exit(1);
        }
    };

    let web_dir = config.web_dir.clone();
    let (sync, metadata_queue) = SyncHub::new();
    let state = AppState {
        pool,
        config: Arc::new(config),
        http,
        sync,
    };
    tokio::spawn(sync::metadata_worker(state.clone(), metadata_queue));

    let app = Router::new()
        .route("/api/health", get(routes::health::health))
        .route("/auth/steam", get(routes::auth::login))
        .route("/auth/steam/callback", get(routes::auth::callback))
        .route("/auth/logout", post(routes::auth::logout))
        .route("/api/me", get(routes::me::me))
        .route(
            "/api/sessions",
            get(routes::sessions::list).delete(routes::sessions::delete_all),
        )
        .route("/api/sessions/{id}", delete(routes::sessions::delete_one))
        .route("/api/sync", post(routes::sync::start))
        .route("/api/sync/events", get(routes::sync::events))
        .route("/api/library", get(routes::library::list))
        .route(
            "/api/library/{entry_id}",
            get(routes::library::get_one).patch(routes::library::set_status),
        )
        .route(
            "/api/library/{entry_id}/achievements",
            get(routes::library::achievements),
        )
        .route(
            "/api/library/{entry_id}/notes",
            get(routes::notes::list).post(routes::notes::create),
        )
        .route(
            "/api/notes/{id}",
            patch(routes::notes::update).delete(routes::notes::delete),
        )
        .route("/api/goals", get(routes::goals::list))
        .route(
            "/api/library/{entry_id}/goals",
            get(routes::goals::list_for_entry).post(routes::goals::create),
        )
        .route("/api/goals/{id}/complete", post(routes::goals::complete))
        .route("/api/goals/{id}/drop", post(routes::goals::drop))
        .route("/api/dashboard", get(routes::dashboard::dashboard))
        .fallback_service(ServeDir::new(web_dir))
        .layer(middleware::from_fn_with_state(
            state.clone(),
            auth::require_same_origin,
        ))
        .layer(SetResponseHeaderLayer::overriding(
            header::CONTENT_SECURITY_POLICY,
            HeaderValue::from_static(CSP),
        ))
        .layer(SetResponseHeaderLayer::overriding(
            header::X_CONTENT_TYPE_OPTIONS,
            HeaderValue::from_static("nosniff"),
        ))
        .layer(SetResponseHeaderLayer::overriding(
            header::REFERRER_POLICY,
            HeaderValue::from_static("same-origin"),
        ))
        // the default levels are debug, so nothing would show with tower_http=info
        .layer(
            TraceLayer::new_for_http()
                .make_span_with(DefaultMakeSpan::new().level(Level::INFO))
                .on_response(DefaultOnResponse::new().level(Level::INFO)),
        )
        .with_state(state);

    tracing::info!("listening on http://{}", listener.local_addr().unwrap());

    axum::serve(listener, app)
        .with_graceful_shutdown(async {
            tokio::signal::ctrl_c().await.ok();
            tracing::info!("shutting down");
        })
        .await
        .unwrap();
}
