use chrono::{DateTime, Utc};
use rust_decimal::Decimal;
use serde::Serialize;
use sqlx::PgPool;

use crate::error::AppError;
use crate::steam::GameMetadata;

#[derive(Serialize, sqlx::FromRow)]
pub struct User {
    pub id: i32,
    pub display_name: String,
    pub avatar_url: Option<String>,
    pub steam_id: String,
    pub created_at: DateTime<Utc>,
    pub steam_synced_at: Option<DateTime<Utc>>,
}

#[derive(Serialize, sqlx::FromRow)]
pub struct Session {
    pub id: i32,
    pub user_agent: Option<String>,
    pub created_at: DateTime<Utc>,
    pub last_seen_at: DateTime<Utc>,
    pub expires_at: DateTime<Utc>,
    pub is_current: bool,
}

pub async fn health(pool: &PgPool) -> Result<(), AppError> {
    sqlx::query("SELECT 1").execute(pool).await?;
    Ok(())
}

pub async fn upsert_user(
    pool: &PgPool,
    steam_id: &str,
    display_name: &str,
    avatar_url: Option<&str>,
) -> Result<i32, AppError> {
    let user_id = sqlx::query_scalar("SELECT api_upsert_user($1, $2, $3)")
        .bind(steam_id)
        .bind(display_name)
        .bind(avatar_url)
        .fetch_one(pool)
        .await?;
    Ok(user_id)
}

pub async fn get_user(pool: &PgPool, user_id: i32) -> Result<User, AppError> {
    let user = sqlx::query_as::<_, User>("SELECT * FROM api_get_user($1)")
        .bind(user_id)
        .fetch_optional(pool)
        .await?;
    // api_get_user returns no row instead of raising P0002
    user.ok_or_else(|| AppError::NotFound(format!("User {user_id} not found")))
}

pub async fn create_session(
    pool: &PgPool,
    user_id: i32,
    token_hash: &[u8],
    user_agent: Option<&str>,
) -> Result<i32, AppError> {
    let session_id = sqlx::query_scalar("SELECT api_create_session($1, $2, $3)")
        .bind(user_id)
        .bind(token_hash)
        .bind(user_agent)
        .fetch_one(pool)
        .await?;
    Ok(session_id)
}

/// returns (session_id, user_id) for a live session
pub async fn get_session_user(
    pool: &PgPool,
    token_hash: &[u8],
) -> Result<Option<(i32, i32)>, AppError> {
    let row = sqlx::query_as("SELECT session_id, user_id FROM api_get_session_user($1)")
        .bind(token_hash)
        .fetch_optional(pool)
        .await?;
    Ok(row)
}

pub async fn get_sessions(
    pool: &PgPool,
    user_id: i32,
    current_session_id: i32,
) -> Result<Vec<Session>, AppError> {
    let sessions = sqlx::query_as::<_, Session>("SELECT * FROM api_get_sessions($1, $2)")
        .bind(user_id)
        .bind(current_session_id)
        .fetch_all(pool)
        .await?;
    Ok(sessions)
}

pub async fn delete_session(pool: &PgPool, user_id: i32, session_id: i32) -> Result<(), AppError> {
    sqlx::query("SELECT api_delete_session($1, $2)")
        .bind(user_id)
        .bind(session_id)
        .execute(pool)
        .await?;
    Ok(())
}

pub async fn delete_user_sessions(pool: &PgPool, user_id: i32) -> Result<(), AppError> {
    sqlx::query("SELECT api_delete_user_sessions($1)")
        .bind(user_id)
        .execute(pool)
        .await?;
    Ok(())
}

#[derive(sqlx::FromRow)]
pub struct ImportedGame {
    pub game_id: i32,
    pub is_new: bool,
}

pub async fn import_owned_game(
    pool: &PgPool,
    user_id: i32,
    steam_app_id: i32,
    title: &str,
    hours_played: Decimal,
    last_played_at: Option<DateTime<Utc>>,
) -> Result<ImportedGame, AppError> {
    let row = sqlx::query_as::<_, ImportedGame>(
        "SELECT game_id, is_new FROM api_import_owned_game($1, $2, $3, $4, $5)",
    )
    .bind(user_id)
    .bind(steam_app_id)
    .bind(title)
    .bind(hours_played)
    .bind(last_played_at)
    .fetch_one(pool)
    .await?;
    Ok(row)
}

pub async fn sync_game_achievements(
    pool: &PgPool,
    user_id: i32,
    game_id: i32,
    snapshot: &serde_json::Value,
) -> Result<(), AppError> {
    sqlx::query("CALL api_sync_game_achievements($1, $2, $3)")
        .bind(user_id)
        .bind(game_id)
        .bind(snapshot)
        .execute(pool)
        .await?;
    Ok(())
}

pub async fn mark_user_synced(pool: &PgPool, user_id: i32) -> Result<DateTime<Utc>, AppError> {
    let synced_at = sqlx::query_scalar("SELECT api_mark_user_synced($1)")
        .bind(user_id)
        .fetch_one(pool)
        .await?;
    Ok(synced_at)
}

#[derive(sqlx::FromRow)]
pub struct MissingMetadata {
    pub steam_app_id: i32,
    pub title: String,
}

pub async fn get_games_missing_metadata(
    pool: &PgPool,
    user_id: i32,
) -> Result<Vec<MissingMetadata>, AppError> {
    let games = sqlx::query_as::<_, MissingMetadata>(
        "SELECT steam_app_id, title FROM api_get_games_missing_metadata($1)",
    )
    .bind(user_id)
    .fetch_all(pool)
    .await?;
    Ok(games)
}

pub async fn upsert_game(
    pool: &PgPool,
    steam_app_id: i32,
    title: &str,
    metadata: &GameMetadata,
) -> Result<i32, AppError> {
    let game_id = sqlx::query_scalar("SELECT api_upsert_game($1, $2, $3, $4, $5, $6, $7)")
        .bind(steam_app_id)
        .bind(title)
        .bind(metadata.developer.as_deref())
        .bind(metadata.release_date)
        .bind(metadata.release_date_raw.as_deref())
        .bind(&metadata.genres)
        .bind(&metadata.platforms)
        .fetch_one(pool)
        .await?;
    Ok(game_id)
}
