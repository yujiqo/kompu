use rust_decimal::Decimal;
use serde::Serialize;
use sqlx::PgPool;

use crate::error::AppError;

#[derive(Serialize, sqlx::FromRow)]
pub struct DashboardTotals {
    pub games_total: i64,
    pub games_backlog: i64,
    pub games_playing: i64,
    pub games_beaten: i64,
    pub games_completed: i64,
    pub games_dropped: i64,
    pub hours_total: Decimal,
    pub achievements_total: i64,
    pub achievements_unlocked: i64,
    pub achievement_percent: Decimal,
}

pub async fn get_dashboard(pool: &PgPool, user_id: i32) -> Result<DashboardTotals, AppError> {
    let totals = sqlx::query_as::<_, DashboardTotals>(
        "SELECT games_total, games_backlog, games_playing, games_beaten, games_completed, \
         games_dropped, hours_total, achievements_total, achievements_unlocked, \
         achievement_percent FROM api_get_dashboard($1)",
    )
    .bind(user_id)
    .fetch_one(pool)
    .await?;
    Ok(totals)
}

#[derive(Serialize, sqlx::FromRow)]
pub struct GenreHours {
    pub genre_name: String,
    pub games_in_genre: i64,
    pub total_hours: Decimal,
}

pub async fn get_hours_by_genre(pool: &PgPool, user_id: i32) -> Result<Vec<GenreHours>, AppError> {
    let rows = sqlx::query_as::<_, GenreHours>(
        "SELECT genre_name, games_in_genre, total_hours FROM api_get_hours_by_genre($1)",
    )
    .bind(user_id)
    .fetch_all(pool)
    .await?;
    Ok(rows)
}

#[derive(Serialize, sqlx::FromRow)]
pub struct GoalsInMonth {
    pub month: String,
    pub achieved: i64,
}

pub async fn get_goals_achieved_by_month(
    pool: &PgPool,
    user_id: i32,
) -> Result<Vec<GoalsInMonth>, AppError> {
    let rows = sqlx::query_as::<_, GoalsInMonth>(
        "SELECT month, achieved FROM api_get_goals_achieved_by_month($1)",
    )
    .bind(user_id)
    .fetch_all(pool)
    .await?;
    Ok(rows)
}

#[derive(Serialize, sqlx::FromRow)]
pub struct MetadataProgress {
    pub games_total: i64,
    pub games_with_metadata: i64,
}

pub async fn get_metadata_progress(
    pool: &PgPool,
    user_id: i32,
) -> Result<MetadataProgress, AppError> {
    let row = sqlx::query_as::<_, MetadataProgress>(
        "SELECT games_total, games_with_metadata FROM api_get_metadata_progress($1)",
    )
    .bind(user_id)
    .fetch_one(pool)
    .await?;
    Ok(row)
}
