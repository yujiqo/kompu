use chrono::{DateTime, NaiveDate, Utc};
use rust_decimal::Decimal;
use serde::Serialize;
use sqlx::PgPool;

use crate::error::AppError;

#[derive(Serialize, sqlx::FromRow)]
pub struct LibraryEntry {
    pub entry_id: i32,
    pub game_id: i32,
    pub steam_app_id: Option<i32>,
    // only used to build poster_url and poster_fallback_url
    #[serde(skip)]
    pub poster_path: Option<String>,
    #[serde(skip)]
    pub header_path: Option<String>,
    pub game_title: String,
    pub developer: Option<String>,
    pub release_date: Option<NaiveDate>,
    pub release_date_raw: Option<String>,
    pub genres: Vec<String>,
    pub platforms: Vec<String>,
    pub status: String,
    pub hours_played: Decimal,
    pub last_played_at: Option<DateTime<Utc>>,
    pub created_at: DateTime<Utc>,
    pub beaten_at: Option<DateTime<Utc>>,
    pub completed_at: Option<DateTime<Utc>>,
}

pub async fn get_library(
    pool: &PgPool,
    user_id: i32,
    status: Option<&str>,
) -> Result<Vec<LibraryEntry>, AppError> {
    let entries = sqlx::query_as::<_, LibraryEntry>("SELECT * FROM api_get_library($1, $2)")
        .bind(user_id)
        .bind(status)
        .fetch_all(pool)
        .await?;
    Ok(entries)
}

pub async fn get_entry(
    pool: &PgPool,
    user_id: i32,
    entry_id: i32,
) -> Result<LibraryEntry, AppError> {
    let entry = sqlx::query_as::<_, LibraryEntry>("SELECT * FROM api_get_entry($1, $2)")
        .bind(user_id)
        .bind(entry_id)
        .fetch_one(pool)
        .await?;
    Ok(entry)
}

pub async fn set_library_status(
    pool: &PgPool,
    user_id: i32,
    entry_id: i32,
    status: &str,
) -> Result<(), AppError> {
    sqlx::query("SELECT api_set_library_status($1, $2, $3)")
        .bind(user_id)
        .bind(entry_id)
        .bind(status)
        .execute(pool)
        .await?;
    Ok(())
}

#[derive(Serialize, sqlx::FromRow)]
pub struct Achievement {
    pub achievement_id: i32,
    pub api_name: String,
    pub name: Option<String>,
    pub description: Option<String>,
    pub hidden: bool,
    pub icon_url: Option<String>,
    pub icon_gray_url: Option<String>,
    pub unlocked: bool,
    pub unlocked_at: Option<DateTime<Utc>>,
}

pub async fn get_achievements(
    pool: &PgPool,
    user_id: i32,
    entry_id: i32,
) -> Result<Vec<Achievement>, AppError> {
    let achievements = sqlx::query_as::<_, Achievement>(
        "SELECT achievement_id, api_name, name, description, hidden, icon_url, icon_gray_url, \
         unlocked, unlocked_at FROM api_get_achievements($1, $2)",
    )
    .bind(user_id)
    .bind(entry_id)
    .fetch_all(pool)
    .await?;
    Ok(achievements)
}
