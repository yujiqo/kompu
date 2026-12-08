use chrono::{DateTime, Utc};
use serde::Serialize;
use sqlx::PgPool;

use crate::error::AppError;

#[derive(Serialize, sqlx::FromRow)]
pub struct Note {
    pub id: i32,
    pub entry_id: i32,
    pub notes: String,
    pub created_at: DateTime<Utc>,
    pub updated_at: Option<DateTime<Utc>>,
}

pub async fn get_notes(pool: &PgPool, user_id: i32, entry_id: i32) -> Result<Vec<Note>, AppError> {
    let notes = sqlx::query_as::<_, Note>(
        "SELECT id, entry_id, notes, created_at, updated_at FROM api_get_play_sessions($1, $2)",
    )
    .bind(user_id)
    .bind(entry_id)
    .fetch_all(pool)
    .await?;
    Ok(notes)
}

pub async fn get_note(pool: &PgPool, user_id: i32, id: i32) -> Result<Note, AppError> {
    let note = sqlx::query_as::<_, Note>(
        "SELECT id, entry_id, notes, created_at, updated_at FROM api_get_play_session($1, $2)",
    )
    .bind(user_id)
    .bind(id)
    .fetch_one(pool)
    .await?;
    Ok(note)
}

pub async fn add_note(
    pool: &PgPool,
    user_id: i32,
    entry_id: i32,
    notes: &str,
) -> Result<i32, AppError> {
    let id = sqlx::query_scalar("SELECT api_add_play_session($1, $2, $3)")
        .bind(user_id)
        .bind(entry_id)
        .bind(notes)
        .fetch_one(pool)
        .await?;
    Ok(id)
}

pub async fn update_note(
    pool: &PgPool,
    user_id: i32,
    id: i32,
    notes: &str,
) -> Result<(), AppError> {
    sqlx::query("SELECT api_update_play_session($1, $2, $3)")
        .bind(user_id)
        .bind(id)
        .bind(notes)
        .execute(pool)
        .await?;
    Ok(())
}

pub async fn delete_note(pool: &PgPool, user_id: i32, id: i32) -> Result<(), AppError> {
    sqlx::query("SELECT api_delete_play_session($1, $2)")
        .bind(user_id)
        .bind(id)
        .execute(pool)
        .await?;
    Ok(())
}
