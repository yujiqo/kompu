use axum::Json;
use axum::extract::State;
use serde::Serialize;

use crate::AppState;
use crate::auth::AuthUser;
use crate::db;
use crate::error::AppError;

#[derive(Serialize)]
pub struct Me {
    #[serde(flatten)]
    user: db::User,
    syncing: bool,
}

pub async fn me(State(state): State<AppState>, user: AuthUser) -> Result<Json<Me>, AppError> {
    let user = db::get_user(&state.pool, user.user_id).await?;
    Ok(Json(Me {
        user,
        syncing: false,
    }))
}
