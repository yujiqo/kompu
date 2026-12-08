use chrono::{DateTime, NaiveDate, Utc};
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
    let entries = sqlx::query_as::<_, LibraryEntry>(
        "SELECT entry_id, game_id, steam_app_id, poster_path, header_path, game_title, \
         developer, release_date, release_date_raw, genres, platforms, status, hours_played, \
         last_played_at, created_at, beaten_at, completed_at FROM api_get_library($1, $2)",
    )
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
    let entry = sqlx::query_as::<_, LibraryEntry>(
        "SELECT entry_id, game_id, steam_app_id, poster_path, header_path, game_title, \
         developer, release_date, release_date_raw, genres, platforms, status, hours_played, \
         last_played_at, created_at, beaten_at, completed_at FROM api_get_entry($1, $2)",
    )
    .bind(user_id)
    .bind(entry_id)
    .fetch_optional(pool)
    .await?;
    // api_get_entry returns no row instead of raising P0002
    entry.ok_or_else(|| AppError::NotFound(format!("Library entry {entry_id} not found")))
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

#[derive(Serialize, sqlx::FromRow)]
pub struct Note {
    pub id: i32,
    pub entry_id: i32,
    pub notes: String,
    pub created_at: DateTime<Utc>,
    pub updated_at: Option<DateTime<Utc>>,
}

pub async fn get_play_sessions(
    pool: &PgPool,
    user_id: i32,
    entry_id: i32,
) -> Result<Vec<Note>, AppError> {
    let notes = sqlx::query_as::<_, Note>(
        "SELECT id, entry_id, notes, created_at, updated_at FROM api_get_play_sessions($1, $2)",
    )
    .bind(user_id)
    .bind(entry_id)
    .fetch_all(pool)
    .await?;
    Ok(notes)
}

pub async fn get_play_session(pool: &PgPool, user_id: i32, id: i32) -> Result<Note, AppError> {
    let note = sqlx::query_as::<_, Note>(
        "SELECT id, entry_id, notes, created_at, updated_at FROM api_get_play_session($1, $2)",
    )
    .bind(user_id)
    .bind(id)
    .fetch_optional(pool)
    .await?;
    // api_get_play_session returns no row instead of raising P0002
    note.ok_or_else(|| AppError::NotFound(format!("Note {id} not found")))
}

pub async fn add_play_session(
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

pub async fn update_play_session(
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

pub async fn delete_play_session(pool: &PgPool, user_id: i32, id: i32) -> Result<(), AppError> {
    sqlx::query("SELECT api_delete_play_session($1, $2)")
        .bind(user_id)
        .bind(id)
        .execute(pool)
        .await?;
    Ok(())
}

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
    let goals = sqlx::query_as::<_, Goal>(
        "SELECT goal_id, entry_id, game_id, steam_app_id, game_title, goal_type, title, status, \
         created_at, achieved_at, library_status, hours_played, achievements_total, \
         achievements_unlocked, achievement_percent FROM api_get_goals($1, $2)",
    )
    .bind(user_id)
    .bind(entry_id)
    .fetch_all(pool)
    .await?;
    Ok(goals)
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
    .fetch_optional(pool)
    .await?;
    // api_get_dashboard returns no row instead of raising P0002
    totals.ok_or_else(|| AppError::NotFound(format!("User {user_id} not found")))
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
