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
        .fetch_one(pool)
        .await?;
    Ok(user)
}

pub async fn mark_user_synced(pool: &PgPool, user_id: i32) -> Result<DateTime<Utc>, AppError> {
    let synced_at = sqlx::query_scalar("SELECT api_mark_user_synced($1)")
        .bind(user_id)
        .fetch_one(pool)
        .await?;
    Ok(synced_at)
}
