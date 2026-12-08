use axum::Json;
use axum::extract::State;
use chrono::{TimeDelta, Utc};
use serde::Serialize;

use crate::AppState;
use crate::auth::AuthUser;
use crate::db;
use crate::error::AppError;
use crate::sync;

#[derive(Serialize)]
pub struct Me {
    #[serde(flatten)]
    user: db::users::User,
    syncing: bool,
}

pub async fn me(State(state): State<AppState>, user: AuthUser) -> Result<Json<Me>, AppError> {
    let user = db::users::get_user(&state.pool, user.user_id).await?;
    let stale = user
        .steam_synced_at
        .is_none_or(|synced_at| Utc::now() - synced_at > TimeDelta::hours(1));
    if stale {
        // a conflict only means a run is already active, which is what we want
        let _ = sync::spawn_run(&state, user.id);
    }
    let syncing = state.sync.is_running(user.id);
    Ok(Json(Me { user, syncing }))
}
