use chrono::{DateTime, Utc};
use rust_decimal::Decimal;
use sqlx::PgPool;

use crate::error::AppError;
use crate::steam::GameMetadata;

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

pub async fn get_games_missing_assets(pool: &PgPool, user_id: i32) -> Result<Vec<i32>, AppError> {
    let app_ids = sqlx::query_scalar("SELECT steam_app_id FROM api_get_games_missing_assets($1)")
        .bind(user_id)
        .fetch_all(pool)
        .await?;
    Ok(app_ids)
}

pub async fn set_game_assets(
    pool: &PgPool,
    steam_app_id: i32,
    poster_path: Option<&str>,
    header_path: Option<&str>,
) -> Result<(), AppError> {
    sqlx::query("SELECT api_set_game_assets($1, $2, $3)")
        .bind(steam_app_id)
        .bind(poster_path)
        .bind(header_path)
        .execute(pool)
        .await?;
    Ok(())
}
