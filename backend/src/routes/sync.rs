use std::convert::Infallible;

use axum::Json;
use axum::extract::State;
use axum::http::StatusCode;
use axum::response::sse::{Event, KeepAlive, Sse};
use futures_util::stream::{self, Stream, StreamExt};
use serde_json::json;
use tokio::sync::broadcast::error::RecvError;

use crate::AppState;
use crate::auth::AuthUser;
use crate::error::AppError;
use crate::sync;

pub async fn start(
    State(state): State<AppState>,
    user: AuthUser,
) -> Result<(StatusCode, Json<serde_json::Value>), AppError> {
    sync::spawn_run(&state, user.user_id)?;
    Ok((StatusCode::ACCEPTED, Json(json!({ "started": true }))))
}

pub async fn events(
    State(state): State<AppState>,
    user: AuthUser,
) -> Sse<impl Stream<Item = Result<Event, Infallible>>> {
    // subscribe before reading the state, so no event falls between the two
    let receiver = state.sync.subscribe(user.user_id);
    let running = state.sync.is_running(user.user_id);
    let first = Event::default()
        .event("state")
        .data(json!({ "running": running }).to_string());

    let updates = stream::unfold(receiver, |mut receiver| async move {
        loop {
            match receiver.recv().await {
                Ok(event) => return Some((event, receiver)),
                // a slow client skips some progress events, the next one has the totals
                Err(RecvError::Lagged(_)) => continue,
                Err(RecvError::Closed) => return None,
            }
        }
    })
    .map(|event| {
        let data = serde_json::to_string(&event).unwrap_or_default();
        Event::default().event(event.name()).data(data)
    });

    let events = stream::once(async { first }).chain(updates).map(Ok);
    Sse::new(events).keep_alive(KeepAlive::default())
}
