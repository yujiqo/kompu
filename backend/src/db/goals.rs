use chrono::{DateTime, Utc};
use rust_decimal::Decimal;
use serde::Serialize;
use sqlx::PgPool;

use crate::error::AppError;

#[derive(Serialize, sqlx::FromRow)]
pub struct Goal {
    pub goal_id: i32,
    pub entry_id: Option<i32>,
    pub game_id: i32,
    pub steam_app_id: Option<i32>,
    pub game_title: String,
    pub goal_type: String,
    pub title: Option<String>,
    pub status: String,
    pub created_at: DateTime<Utc>,
    pub achieved_at: Option<DateTime<Utc>>,
    pub library_status: Option<String>,
    pub hours_played: Option<Decimal>,
    pub achievements_total: i64,
    pub achievements_unlocked: i64,
    pub achievement_percent: Decimal,
}

pub async fn get_goals(
    pool: &PgPool,
    user_id: i32,
    entry_id: Option<i32>,
) -> Result<Vec<Goal>, AppError> {
    let goals = sqlx::query_as::<_, Goal>("SELECT * FROM api_get_goals($1, $2)")
        .bind(user_id)
        .bind(entry_id)
        .fetch_all(pool)
        .await?;
    Ok(goals)
}

pub async fn get_goal(pool: &PgPool, user_id: i32, goal_id: i32) -> Result<Goal, AppError> {
    let goal = sqlx::query_as::<_, Goal>("SELECT * FROM api_get_goal($1, $2)")
        .bind(user_id)
        .bind(goal_id)
        .fetch_one(pool)
        .await?;
    Ok(goal)
}

pub async fn create_goal(
    pool: &PgPool,
    user_id: i32,
    entry_id: i32,
    goal_type: &str,
    title: Option<&str>,
) -> Result<i32, AppError> {
    let goal_id = sqlx::query_scalar("SELECT api_create_goal($1, $2, $3, $4)")
        .bind(user_id)
        .bind(entry_id)
        .bind(goal_type)
        .bind(title)
        .fetch_one(pool)
        .await?;
    Ok(goal_id)
}

pub async fn complete_goal(pool: &PgPool, user_id: i32, goal_id: i32) -> Result<(), AppError> {
    sqlx::query("SELECT api_complete_goal($1, $2)")
        .bind(user_id)
        .bind(goal_id)
        .execute(pool)
        .await?;
    Ok(())
}

pub async fn drop_goal(pool: &PgPool, user_id: i32, goal_id: i32) -> Result<(), AppError> {
    sqlx::query("SELECT api_drop_goal($1, $2)")
        .bind(user_id)
        .bind(goal_id)
        .execute(pool)
        .await?;
    Ok(())
}
