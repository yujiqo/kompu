use chrono::{DateTime, Utc};
use serde::Serialize;
use sqlx::PgPool;

use crate::error::AppError;

#[derive(Serialize, sqlx::FromRow)]
pub struct Session {
    pub id: i32,
    pub user_agent: Option<String>,
    pub created_at: DateTime<Utc>,
    pub last_seen_at: DateTime<Utc>,
    pub expires_at: DateTime<Utc>,
    pub is_current: bool,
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
