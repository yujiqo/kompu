use axum::Json;
use axum::extract::{Path, State};
use axum::http::StatusCode;
use axum::response::{IntoResponse, Response};
use axum_extra::extract::cookie::CookieJar;

use crate::AppState;
use crate::auth::{self, AuthUser};
use crate::db;
use crate::error::AppError;

pub async fn list(
    State(state): State<AppState>,
    user: AuthUser,
) -> Result<Json<Vec<db::sessions::Session>>, AppError> {
    let sessions = db::sessions::get_sessions(&state.pool, user.user_id, user.session_id).await?;
    Ok(Json(sessions))
}

pub async fn delete_one(
    State(state): State<AppState>,
    user: AuthUser,
    jar: CookieJar,
    Path(id): Path<i32>,
) -> Result<Response, AppError> {
    db::sessions::delete_session(&state.pool, user.user_id, id).await?;
    if id == user.session_id {
        let jar = jar.add(auth::remove_session_cookie());
        return Ok((jar, StatusCode::NO_CONTENT).into_response());
    }
    Ok(StatusCode::NO_CONTENT.into_response())
}

pub async fn delete_all(
    State(state): State<AppState>,
    user: AuthUser,
    jar: CookieJar,
) -> Result<Response, AppError> {
    db::sessions::delete_user_sessions(&state.pool, user.user_id).await?;
    let jar = jar.add(auth::remove_session_cookie());
    Ok((jar, StatusCode::NO_CONTENT).into_response())
}
