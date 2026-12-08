use axum::Json;
use axum::extract::State;
use serde::Serialize;

use crate::AppState;
use crate::auth::AuthUser;
use crate::db;
use crate::error::AppError;

#[derive(Serialize)]
pub struct Dashboard {
    totals: db::DashboardTotals,
    hours_by_genre: Vec<db::GenreHours>,
    goals_by_month: Vec<db::GoalsInMonth>,
    metadata: db::MetadataProgress,
}

pub async fn dashboard(
    State(state): State<AppState>,
    user: AuthUser,
) -> Result<Json<Dashboard>, AppError> {
    let (totals, hours_by_genre, goals_by_month, metadata) = tokio::try_join!(
        db::get_dashboard(&state.pool, user.user_id),
        db::get_hours_by_genre(&state.pool, user.user_id),
        db::get_goals_achieved_by_month(&state.pool, user.user_id),
        db::get_metadata_progress(&state.pool, user.user_id),
    )?;
    Ok(Json(Dashboard {
        totals,
        hours_by_genre,
        goals_by_month,
        metadata,
    }))
}
