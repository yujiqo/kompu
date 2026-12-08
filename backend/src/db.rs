use chrono::{DateTime, Utc};
use serde::Serialize;
use sqlx::PgPool;

use crate::error::AppError;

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
