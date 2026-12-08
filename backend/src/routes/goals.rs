use axum::Json;
use axum::extract::rejection::JsonRejection;
use axum::extract::{Path, Query, State};
use axum::http::StatusCode;
use serde::Deserialize;

use crate::AppState;
use crate::auth::AuthUser;
use crate::db;
use crate::error::AppError;

const GOAL_TYPES: [&str; 3] = ["beat", "complete", "custom"];
const GOAL_STATUSES: [&str; 3] = ["active", "achieved", "dropped"];
const MAX_TITLE_CHARS: usize = 200;

/// returns the trimmed title, or None when it is missing or blank
fn validate_goal<'a>(goal_type: &str, title: Option<&'a str>) -> Result<Option<&'a str>, AppError> {
    if !GOAL_TYPES.contains(&goal_type) {
        return Err(AppError::Invalid(format!(
            "goal_type must be one of {}",
            GOAL_TYPES.join(", ")
        )));
    }
    let title = title.map(str::trim).filter(|title| !title.is_empty());
    if goal_type == "custom" && title.is_none() {
        return Err(AppError::Invalid("a custom goal needs a title".into()));
    }
    // chars, not bytes, to match char_length in PostgreSQL
    if title.is_some_and(|title| title.chars().count() > MAX_TITLE_CHARS) {
        return Err(AppError::Invalid(format!(
            "title must be at most {MAX_TITLE_CHARS} characters"
        )));
    }
    Ok(title)
}

/// the write routines return only the id, the response is the full goal
fn find_goal(goals: Vec<db::Goal>, goal_id: i32) -> Result<db::Goal, AppError> {
    goals
        .into_iter()
        .find(|goal| goal.goal_id == goal_id)
        .ok_or_else(|| AppError::Internal(format!("goal {goal_id} missing after a write")))
}

#[derive(Deserialize)]
pub struct GoalFilter {
    status: Option<String>,
}

pub async fn list(
    State(state): State<AppState>,
    user: AuthUser,
    Query(filter): Query<GoalFilter>,
) -> Result<Json<Vec<db::Goal>>, AppError> {
    if let Some(status) = &filter.status
        && !GOAL_STATUSES.contains(&status.as_str())
    {
        return Err(AppError::Invalid(format!(
            "status must be one of {}",
            GOAL_STATUSES.join(", ")
        )));
    }
    let mut goals = db::get_goals(&state.pool, user.user_id, None).await?;
    if let Some(status) = &filter.status {
        goals.retain(|goal| &goal.status == status);
    }
    Ok(Json(goals))
}

pub async fn list_for_entry(
    State(state): State<AppState>,
    user: AuthUser,
    Path(entry_id): Path<i32>,
) -> Result<Json<Vec<db::Goal>>, AppError> {
    // api_get_goals returns an empty list for someone else's entry,
    // get_entry turns that case into a 404
    let (_, goals) = tokio::try_join!(
        db::get_entry(&state.pool, user.user_id, entry_id),
        db::get_goals(&state.pool, user.user_id, Some(entry_id)),
    )?;
    Ok(Json(goals))
}

#[derive(Deserialize)]
pub struct NewGoal {
    goal_type: String,
    title: Option<String>,
}

pub async fn create(
    State(state): State<AppState>,
    user: AuthUser,
    Path(entry_id): Path<i32>,
    body: Result<Json<NewGoal>, JsonRejection>,
) -> Result<(StatusCode, Json<db::Goal>), AppError> {
    let Json(body) = body?;
    let title = validate_goal(&body.goal_type, body.title.as_deref())?;
    let goal_id =
        db::create_goal(&state.pool, user.user_id, entry_id, &body.goal_type, title).await?;
    let goals = db::get_goals(&state.pool, user.user_id, Some(entry_id)).await?;
    Ok((StatusCode::CREATED, Json(find_goal(goals, goal_id)?)))
}

pub async fn complete(
    State(state): State<AppState>,
    user: AuthUser,
    Path(goal_id): Path<i32>,
) -> Result<Json<db::Goal>, AppError> {
    db::complete_goal(&state.pool, user.user_id, goal_id).await?;
    let goals = db::get_goals(&state.pool, user.user_id, None).await?;
    Ok(Json(find_goal(goals, goal_id)?))
}

pub async fn drop(
    State(state): State<AppState>,
    user: AuthUser,
    Path(goal_id): Path<i32>,
) -> Result<Json<db::Goal>, AppError> {
    db::drop_goal(&state.pool, user.user_id, goal_id).await?;
    let goals = db::get_goals(&state.pool, user.user_id, None).await?;
    Ok(Json(find_goal(goals, goal_id)?))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn goal_types_and_titles() {
        assert_eq!(validate_goal("beat", None).unwrap(), None);
        assert_eq!(validate_goal("complete", Some("  ")).unwrap(), None);
        assert_eq!(
            validate_goal("custom", Some(" find every key ")).unwrap(),
            Some("find every key")
        );
        assert!(validate_goal("custom", None).is_err());
        assert!(validate_goal("custom", Some("   ")).is_err());
        assert!(validate_goal("Beat", None).is_err());
        assert!(validate_goal("finish", None).is_err());
    }

    #[test]
    fn title_length() {
        let max = "a".repeat(MAX_TITLE_CHARS);
        let too_long = "a".repeat(MAX_TITLE_CHARS + 1);
        assert!(validate_goal("custom", Some(&max)).is_ok());
        assert!(validate_goal("custom", Some(&too_long)).is_err());
        assert!(validate_goal("beat", Some(&too_long)).is_err());
        assert!(validate_goal("custom", Some(&"ö".repeat(MAX_TITLE_CHARS))).is_ok());
    }
}
