use axum::Json;
use axum::extract::rejection::JsonRejection;
use axum::extract::{Path, State};
use axum::http::StatusCode;
use serde::Deserialize;

use crate::AppState;
use crate::auth::AuthUser;
use crate::db;
use crate::error::AppError;

const MAX_NOTE_CHARS: usize = 10000;

/// returns the trimmed text
fn validate_notes(notes: &str) -> Result<&str, AppError> {
    let notes = notes.trim();
    if notes.is_empty() {
        return Err(AppError::Invalid("notes must not be empty".into()));
    }
    // chars, not bytes, to match char_length in PostgreSQL
    if notes.chars().count() > MAX_NOTE_CHARS {
        return Err(AppError::Invalid(format!(
            "notes must be at most {MAX_NOTE_CHARS} characters"
        )));
    }
    Ok(notes)
}

#[derive(Deserialize)]
pub struct NoteBody {
    notes: String,
}

pub async fn list(
    State(state): State<AppState>,
    user: AuthUser,
    Path(entry_id): Path<i32>,
) -> Result<Json<Vec<db::notes::Note>>, AppError> {
    let notes = db::notes::get_notes(&state.pool, user.user_id, entry_id).await?;
    Ok(Json(notes))
}

pub async fn create(
    State(state): State<AppState>,
    user: AuthUser,
    Path(entry_id): Path<i32>,
    body: Result<Json<NoteBody>, JsonRejection>,
) -> Result<(StatusCode, Json<db::notes::Note>), AppError> {
    let Json(body) = body?;
    let notes = validate_notes(&body.notes)?;
    let id = db::notes::add_note(&state.pool, user.user_id, entry_id, notes).await?;
    let note = db::notes::get_note(&state.pool, user.user_id, id).await?;
    Ok((StatusCode::CREATED, Json(note)))
}

pub async fn update(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<i32>,
    body: Result<Json<NoteBody>, JsonRejection>,
) -> Result<Json<db::notes::Note>, AppError> {
    let Json(body) = body?;
    let notes = validate_notes(&body.notes)?;
    db::notes::update_note(&state.pool, user.user_id, id, notes).await?;
    let note = db::notes::get_note(&state.pool, user.user_id, id).await?;
    Ok(Json(note))
}

pub async fn delete(
    State(state): State<AppState>,
    user: AuthUser,
    Path(id): Path<i32>,
) -> Result<StatusCode, AppError> {
    db::notes::delete_note(&state.pool, user.user_id, id).await?;
    Ok(StatusCode::NO_CONTENT)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn note_length() {
        assert_eq!(
            validate_notes("  stopped at chapter 3 \n").unwrap(),
            "stopped at chapter 3"
        );
        assert!(validate_notes("").is_err());
        assert!(validate_notes(" \n\t ").is_err());
        assert!(validate_notes(&"a".repeat(MAX_NOTE_CHARS)).is_ok());
        assert!(validate_notes(&"a".repeat(MAX_NOTE_CHARS + 1)).is_err());
        // 10000 characters but 30000 bytes
        assert!(validate_notes(&"あ".repeat(MAX_NOTE_CHARS)).is_ok());
    }
}
