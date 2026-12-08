use axum::Json;
use axum::extract::rejection::JsonRejection;
use axum::extract::{Path, Query, State};
use serde::{Deserialize, Serialize};

use crate::AppState;
use crate::auth::AuthUser;
use crate::db;
use crate::error::AppError;

const STATUSES: [&str; 5] = ["backlog", "playing", "beaten", "completed", "dropped"];

const POSTER_BASE: &str = "https://shared.cloudflare.steamstatic.com/store_item_assets/steam/apps";

#[derive(Serialize)]
pub struct LibraryEntry {
    #[serde(flatten)]
    entry: db::LibraryEntry,
    poster_url: Option<String>,
    poster_fallback_url: Option<String>,
}

impl From<db::LibraryEntry> for LibraryEntry {
    fn from(entry: db::LibraryEntry) -> Self {
        let (poster_url, poster_fallback_url) = match entry.steam_app_id {
            Some(app_id) => {
                let (poster, fallback) = poster_urls(app_id);
                (Some(poster), Some(fallback))
            }
            None => (None, None),
        };
        LibraryEntry {
            entry,
            poster_url,
            poster_fallback_url,
        }
    }
}

/// returns (poster, fallback). not every game has the tall library image,
/// but every store page has header.jpg
fn poster_urls(steam_app_id: i32) -> (String, String) {
    (
        format!("{POSTER_BASE}/{steam_app_id}/library_600x900.jpg"),
        format!("{POSTER_BASE}/{steam_app_id}/header.jpg"),
    )
}

fn validate_status(status: &str) -> Result<(), AppError> {
    if STATUSES.contains(&status) {
        Ok(())
    } else {
        Err(AppError::Invalid(format!(
            "status must be one of {}",
            STATUSES.join(", ")
        )))
    }
}

#[derive(Deserialize)]
pub struct LibraryFilter {
    status: Option<String>,
}

pub async fn list(
    State(state): State<AppState>,
    user: AuthUser,
    Query(filter): Query<LibraryFilter>,
) -> Result<Json<Vec<LibraryEntry>>, AppError> {
    if let Some(status) = &filter.status {
        validate_status(status)?;
    }
    let entries = db::get_library(&state.pool, user.user_id, filter.status.as_deref()).await?;
    Ok(Json(entries.into_iter().map(LibraryEntry::from).collect()))
}

pub async fn get_one(
    State(state): State<AppState>,
    user: AuthUser,
    Path(entry_id): Path<i32>,
) -> Result<Json<LibraryEntry>, AppError> {
    let entry = db::get_entry(&state.pool, user.user_id, entry_id).await?;
    Ok(Json(entry.into()))
}

#[derive(Deserialize)]
pub struct StatusChange {
    status: String,
}

pub async fn set_status(
    State(state): State<AppState>,
    user: AuthUser,
    Path(entry_id): Path<i32>,
    body: Result<Json<StatusChange>, JsonRejection>,
) -> Result<Json<LibraryEntry>, AppError> {
    let Json(body) = body?;
    validate_status(&body.status)?;
    db::set_library_status(&state.pool, user.user_id, entry_id, &body.status).await?;
    let entry = db::get_entry(&state.pool, user.user_id, entry_id).await?;
    Ok(Json(entry.into()))
}

pub async fn achievements(
    State(state): State<AppState>,
    user: AuthUser,
    Path(entry_id): Path<i32>,
) -> Result<Json<Vec<db::Achievement>>, AppError> {
    // api_get_achievements returns an empty list for someone else's entry,
    // get_entry turns that case into a 404
    let (_, achievements) = tokio::try_join!(
        db::get_entry(&state.pool, user.user_id, entry_id),
        db::get_achievements(&state.pool, user.user_id, entry_id),
    )?;
    Ok(Json(achievements))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn poster_urls_use_app_id() {
        let (poster, fallback) = poster_urls(620);
        assert_eq!(
            poster,
            "https://shared.cloudflare.steamstatic.com/store_item_assets/steam/apps/620/library_600x900.jpg"
        );
        assert_eq!(
            fallback,
            "https://shared.cloudflare.steamstatic.com/store_item_assets/steam/apps/620/header.jpg"
        );
    }

    #[test]
    fn status_values() {
        for status in STATUSES {
            assert!(validate_status(status).is_ok());
        }
        assert!(validate_status("Playing").is_err());
        assert!(validate_status("").is_err());
        assert!(validate_status("wishlist").is_err());
    }
}
