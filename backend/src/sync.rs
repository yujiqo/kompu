use std::collections::{HashMap, HashSet};
use std::sync::{Arc, Mutex, MutexGuard, PoisonError};
use std::time::Duration;

use chrono::{DateTime, Utc};
use futures_util::{StreamExt, stream};
use rust_decimal::Decimal;
use serde::Serialize;
use serde_json::{Value, json};
use tokio::sync::{broadcast, mpsc};

use crate::AppState;
use crate::db;
use crate::error::AppError;
use crate::steam::{self, PlayerAchievement, SchemaAchievement, SteamError};

const ACHIEVEMENT_CONCURRENCY: usize = 8;
const PROGRESS_EVERY: usize = 10;
// the store allows about 200 appdetails requests per 5 minutes per ip
const METADATA_SPACING: Duration = Duration::from_millis(1500);
const RATE_LIMIT_PAUSE: Duration = Duration::from_secs(60);
// steam doesn't document a limit for GetItems. 92 ids in one request worked in a manual test
const ASSETS_BATCH: usize = 50;

#[derive(Clone, Copy, Debug, PartialEq, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum Phase {
    Library,
    Achievements,
}

// untagged: the variant becomes the sse event name, the fields the data
#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(untagged)]
pub enum SyncEvent {
    Progress {
        phase: Phase,
        done: usize,
        total: usize,
    },
    Done {
        games: usize,
        achievements_refreshed: usize,
    },
    Failed {
        message: String,
    },
}

impl SyncEvent {
    pub fn name(&self) -> &'static str {
        match self {
            SyncEvent::Progress { .. } => "progress",
            SyncEvent::Done { .. } => "done",
            SyncEvent::Failed { .. } => "failed",
        }
    }
}

#[derive(Default)]
struct Runs {
    channels: HashMap<i32, broadcast::Sender<SyncEvent>>,
    running: HashSet<i32>,
}

impl Runs {
    fn channel(&mut self, user_id: i32) -> &broadcast::Sender<SyncEvent> {
        self.channels
            .entry(user_id)
            .or_insert_with(|| broadcast::channel(64).0)
    }
}

#[derive(Clone)]
pub struct SyncHub {
    runs: Arc<Mutex<Runs>>,
    metadata_queue: mpsc::UnboundedSender<i32>,
}

impl SyncHub {
    pub fn new() -> (SyncHub, mpsc::UnboundedReceiver<i32>) {
        let (metadata_queue, receiver) = mpsc::unbounded_channel();
        let hub = SyncHub {
            runs: Arc::default(),
            metadata_queue,
        };
        (hub, receiver)
    }

    // nothing panics while holding the lock, so a poisoned mutex still has valid data
    fn runs(&self) -> MutexGuard<'_, Runs> {
        self.runs.lock().unwrap_or_else(PoisonError::into_inner)
    }

    pub fn start(&self, user_id: i32) -> Result<(), AppError> {
        if self.runs().running.insert(user_id) {
            Ok(())
        } else {
            Err(AppError::Conflict("A sync is already running".to_string()))
        }
    }

    pub fn subscribe(&self, user_id: i32) -> broadcast::Receiver<SyncEvent> {
        self.runs().channel(user_id).subscribe()
    }

    pub fn is_running(&self, user_id: i32) -> bool {
        self.runs().running.contains(&user_id)
    }

    fn send(&self, user_id: i32, event: SyncEvent) {
        // an error only means nobody is listening right now
        let _ = self.runs().channel(user_id).send(event);
    }

    // the lock is released before the last event, so a client that reacts to
    // `done` with a new POST doesn't get a 409
    fn finish(&self, user_id: i32, event: SyncEvent) {
        let mut runs = self.runs();
        runs.running.remove(&user_id);
        let _ = runs.channel(user_id).send(event);
    }
}

/// takes the user's lock and runs the sync in the background
pub fn spawn_run(state: &AppState, user_id: i32) -> Result<(), AppError> {
    state.sync.start(user_id)?;
    let state = state.clone();
    tokio::spawn(async move {
        // the inner task turns a panic into a JoinError, so the lock is released in every case
        let task_state = state.clone();
        let result = tokio::spawn(async move { run_sync(&task_state, user_id).await }).await;
        let event = match result {
            Ok(Ok((games, achievements_refreshed))) => SyncEvent::Done {
                games,
                achievements_refreshed,
            },
            Ok(Err(err)) => {
                tracing::warn!(user_id, "sync failed: {err}");
                let message = match err {
                    AppError::Internal(_) => "Sync failed, try again later".to_string(),
                    other => other.to_string(),
                };
                SyncEvent::Failed { message }
            }
            Err(err) => {
                tracing::error!(user_id, "sync task crashed: {err}");
                SyncEvent::Failed {
                    message: "Sync failed, try again later".to_string(),
                }
            }
        };
        state.sync.finish(user_id, event);
    });
    Ok(())
}

/// returns the number of games and of achievement refreshes that succeeded
async fn run_sync(state: &AppState, user_id: i32) -> Result<(usize, usize), AppError> {
    let hub = &state.sync;
    let user = db::users::get_user(&state.pool, user_id).await?;
    let previous_sync = user.steam_synced_at;

    let owned =
        steam::get_owned_games(&state.http, &state.config.steam_api_key, &user.steam_id).await?;
    let total = owned.len();
    hub.send(user_id, progress(Phase::Library, 0, total));

    let mut to_refresh = Vec::new();
    for (index, game) in owned.iter().enumerate() {
        let app_id = i32::try_from(game.appid)
            .map_err(|_| AppError::Internal(format!("app id {} is too large", game.appid)))?;
        // a few apps come without a name, and the db needs a title
        let title = match game.name.trim() {
            "" => format!("App {}", game.appid),
            name => name.to_string(),
        };
        let hours = Decimal::from(game.playtime_forever) / Decimal::from(60);
        let last_played = unix_time(game.rtime_last_played);

        let imported =
            db::sync::import_owned_game(&state.pool, user_id, app_id, &title, hours, last_played)
                .await?;
        if needs_achievement_refresh(
            imported.is_new,
            game.playtime_forever,
            last_played,
            previous_sync,
        ) {
            to_refresh.push((imported.game_id, game.appid));
        }

        let done = index + 1;
        if done % PROGRESS_EVERY == 0 || done == total {
            hub.send(user_id, progress(Phase::Library, done, total));
        }
    }

    refresh_assets(state, user_id).await;

    let refresh_total = to_refresh.len();
    hub.send(user_id, progress(Phase::Achievements, 0, refresh_total));

    let steam_id = user.steam_id.as_str();
    let mut results = stream::iter(to_refresh)
        .map(|(game_id, app_id)| async move {
            let result = refresh_achievements(state, user_id, steam_id, game_id, app_id).await;
            (app_id, result)
        })
        .buffer_unordered(ACHIEVEMENT_CONCURRENCY);

    let mut done = 0;
    let mut refreshed = 0;
    while let Some((app_id, result)) = results.next().await {
        done += 1;
        match result {
            Ok(()) => refreshed += 1,
            Err(err) => tracing::warn!(user_id, app_id, "achievement refresh failed: {err}"),
        }
        if done % PROGRESS_EVERY == 0 || done == refresh_total {
            hub.send(user_id, progress(Phase::Achievements, done, refresh_total));
        }
    }

    // after a failed game steam_synced_at stays, so the next run retries it
    if refreshed == refresh_total {
        db::users::mark_user_synced(&state.pool, user_id).await?;
    } else {
        tracing::warn!(
            user_id,
            "{} achievement refreshes failed, not marking the user as synced",
            refresh_total - refreshed
        );
    }

    let _ = hub.metadata_queue.send(user_id);
    Ok((total, refreshed))
}

/// images are not worth failing a run for, so errors are only logged. a game
/// without paths is asked again on the next run
async fn refresh_assets(state: &AppState, user_id: i32) {
    let app_ids = match db::sync::get_games_missing_assets(&state.pool, user_id).await {
        Ok(app_ids) => app_ids,
        Err(err) => {
            tracing::warn!(user_id, "can't read games missing assets: {err}");
            return;
        }
    };
    for batch in app_ids.chunks(ASSETS_BATCH) {
        let assets = match steam::get_store_assets(&state.http, batch).await {
            Ok(assets) => assets,
            Err(err) => {
                tracing::warn!(user_id, "store assets failed: {err:?}");
                continue;
            }
        };
        for item in assets {
            let poster = item.poster_path.as_deref();
            let header = item.header_path.as_deref();
            if let Err(err) =
                db::sync::set_game_assets(&state.pool, item.app_id, poster, header).await
            {
                tracing::warn!(app_id = item.app_id, "can't store assets: {err}");
            }
        }
    }
}

fn progress(phase: Phase, done: usize, total: usize) -> SyncEvent {
    SyncEvent::Progress { phase, done, total }
}

// steam uses 0 for "never"
fn unix_time(seconds: i64) -> Option<DateTime<Utc>> {
    if seconds > 0 {
        DateTime::from_timestamp(seconds, 0)
    } else {
        None
    }
}

/// without a previous sync (the first run, or every run after a failed first run)
/// every played game is refreshed
pub fn needs_achievement_refresh(
    is_new: bool,
    playtime_minutes: u64,
    last_played: Option<DateTime<Utc>>,
    previous_sync: Option<DateTime<Utc>>,
) -> bool {
    match previous_sync {
        None => playtime_minutes > 0,
        Some(previous) => {
            (is_new && playtime_minutes > 0) || last_played.is_some_and(|t| t > previous)
        }
    }
}

async fn refresh_achievements(
    state: &AppState,
    user_id: i32,
    steam_id: &str,
    game_id: i32,
    app_id: u32,
) -> Result<(), AppError> {
    let key = &state.config.steam_api_key;
    let schema = match steam::get_schema_for_game(&state.http, key, app_id).await {
        Err(SteamError::NoStats) => Vec::new(),
        result => result?,
    };
    // no achievements in the schema, so there is nothing to ask the player about
    let player = if schema.is_empty() {
        Vec::new()
    } else {
        match steam::get_player_achievements(&state.http, key, steam_id, app_id).await {
            Err(SteamError::NoStats) => Vec::new(),
            result => result?,
        }
    };
    let snapshot = merge_achievements(schema, player);
    db::sync::sync_game_achievements(&state.pool, user_id, game_id, &snapshot).await
}

/// the snapshot for api_sync_game_achievements, one item per schema achievement
pub fn merge_achievements(schema: Vec<SchemaAchievement>, player: Vec<PlayerAchievement>) -> Value {
    let player: HashMap<String, PlayerAchievement> =
        player.into_iter().map(|p| (p.apiname.clone(), p)).collect();

    let items = schema
        .into_iter()
        .map(|a| {
            let unlocked = player.get(&a.name).filter(|p| p.achieved == 1);
            json!({
                "api_name": a.name,
                "name": a.display_name,
                "description": a.description,
                "hidden": a.hidden != 0,
                "icon_url": a.icon,
                "icon_gray_url": a.icongray,
                "unlocked": unlocked.is_some(),
                "unlocked_at": unlocked
                    .and_then(|p| unix_time(p.unlocktime))
                    .map(|t| t.to_rfc3339()),
            })
        })
        .collect();
    Value::Array(items)
}

/// one worker for the whole process, so the store rate limit holds across users
pub async fn metadata_worker(state: AppState, mut queue: mpsc::UnboundedReceiver<i32>) {
    let mut processed = HashSet::new();
    while let Some(user_id) = queue.recv().await {
        let games = match db::sync::get_games_missing_metadata(&state.pool, user_id).await {
            Ok(games) => games,
            Err(err) => {
                tracing::error!(user_id, "can't read games missing metadata: {err}");
                continue;
            }
        };

        for game in games {
            let app_id = game.steam_app_id;
            // failed apps count too, so a broken app isn't retried on every sync
            if !processed.insert(app_id) {
                continue;
            }

            let result = loop {
                tokio::time::sleep(METADATA_SPACING).await;
                match steam::get_app_details(&state.http, app_id).await {
                    Err(SteamError::RateLimited) => {
                        tracing::warn!(app_id, "store rate limit, waiting 60 seconds");
                        tokio::time::sleep(RATE_LIMIT_PAUSE).await;
                    }
                    result => break result,
                }
            };

            // success: false still stores the title, so the game isn't asked for again
            let metadata = match result {
                Ok(metadata) => metadata.unwrap_or_default(),
                Err(err) => {
                    tracing::warn!(app_id, "metadata failed: {err:?}");
                    continue;
                }
            };
            if let Err(err) =
                db::sync::upsert_game(&state.pool, app_id, &game.title, &metadata).await
            {
                tracing::warn!(app_id, "can't store metadata: {err}");
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn time(seconds: i64) -> Option<DateTime<Utc>> {
        DateTime::from_timestamp(seconds, 0)
    }

    #[test]
    fn refresh_rule() {
        let previous = time(1_000_000);

        assert!(!needs_achievement_refresh(true, 0, None, None));
        assert!(needs_achievement_refresh(true, 5, None, None));
        // a failed first run leaves no sync time, so old entries are retried
        assert!(needs_achievement_refresh(false, 5, None, None));

        assert!(needs_achievement_refresh(true, 5, None, previous));
        assert!(!needs_achievement_refresh(true, 0, None, previous));
        assert!(!needs_achievement_refresh(
            false,
            5,
            time(999_999),
            previous
        ));
        assert!(!needs_achievement_refresh(false, 5, None, previous));
        assert!(needs_achievement_refresh(
            false,
            5,
            time(1_000_001),
            previous
        ));
    }

    #[test]
    fn merge() {
        let schema = vec![
            SchemaAchievement {
                name: "A".to_string(),
                display_name: Some("First".to_string()),
                description: Some("Do it".to_string()),
                hidden: 0,
                icon: Some("https://example.com/a.jpg".to_string()),
                icongray: Some("https://example.com/a_gray.jpg".to_string()),
            },
            SchemaAchievement {
                name: "B".to_string(),
                display_name: Some("Second".to_string()),
                description: None,
                hidden: 1,
                icon: None,
                icongray: None,
            },
            SchemaAchievement {
                name: "C".to_string(),
                display_name: None,
                description: None,
                hidden: 0,
                icon: None,
                icongray: None,
            },
        ];
        let player = vec![
            PlayerAchievement {
                apiname: "A".to_string(),
                achieved: 1,
                unlocktime: 1733616000,
            },
            PlayerAchievement {
                apiname: "B".to_string(),
                achieved: 0,
                unlocktime: 0,
            },
            PlayerAchievement {
                apiname: "NOT_IN_SCHEMA".to_string(),
                achieved: 1,
                unlocktime: 1733616000,
            },
        ];

        assert_eq!(
            merge_achievements(schema, player),
            json!([
                {
                    "api_name": "A", "name": "First", "description": "Do it", "hidden": false,
                    "icon_url": "https://example.com/a.jpg",
                    "icon_gray_url": "https://example.com/a_gray.jpg",
                    "unlocked": true, "unlocked_at": "2024-12-08T00:00:00+00:00"
                },
                {
                    "api_name": "B", "name": "Second", "description": null, "hidden": true,
                    "icon_url": null, "icon_gray_url": null,
                    "unlocked": false, "unlocked_at": null
                },
                {
                    "api_name": "C", "name": null, "description": null, "hidden": false,
                    "icon_url": null, "icon_gray_url": null,
                    "unlocked": false, "unlocked_at": null
                }
            ])
        );
        assert_eq!(merge_achievements(Vec::new(), Vec::new()), json!([]));
    }

    #[test]
    fn event_json() {
        let event = progress(Phase::Achievements, 3, 10);
        assert_eq!(event.name(), "progress");
        assert_eq!(
            serde_json::to_value(&event).unwrap(),
            json!({"phase": "achievements", "done": 3, "total": 10})
        );
        let done = SyncEvent::Done {
            games: 2,
            achievements_refreshed: 1,
        };
        assert_eq!(done.name(), "done");
        assert_eq!(
            serde_json::to_value(&done).unwrap(),
            json!({"games": 2, "achievements_refreshed": 1})
        );
    }
}
