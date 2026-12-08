use reqwest::Client;
use serde::Deserialize;
use url::Url;

use crate::error::AppError;

pub struct PlayerSummary {
    pub display_name: String,
    pub avatar_url: Option<String>,
}

#[derive(Deserialize)]
struct SummariesResponse {
    response: SummariesPlayers,
}

#[derive(Deserialize)]
struct SummariesPlayers {
    players: Vec<SummariesPlayer>,
}

#[derive(Deserialize)]
struct SummariesPlayer {
    personaname: String,
    avatarfull: Option<String>,
}

pub async fn get_player_summary(
    http: &Client,
    key: &str,
    steam_id: &str,
) -> Result<PlayerSummary, AppError> {
    let url = Url::parse_with_params(
        "https://api.steampowered.com/ISteamUser/GetPlayerSummaries/v2/",
        &[("key", key), ("steamids", steam_id)],
    )
    .map_err(|err| AppError::Internal(err.to_string()))?;

    // without_url: the url contains the api key, and reqwest errors print it
    let body: SummariesResponse = http
        .get(url)
        .send()
        .await
        .and_then(|res| res.error_for_status())
        .map_err(|err| steam_error(err.without_url()))?
        .json()
        .await
        .map_err(|err| steam_error(err.without_url()))?;

    match body.response.players.into_iter().next() {
        Some(player) => Ok(PlayerSummary {
            display_name: player.personaname,
            avatar_url: player.avatarfull,
        }),
        None => Err(AppError::SteamUnavailable(
            "Steam returned no profile".to_string(),
        )),
    }
}

fn steam_error(err: reqwest::Error) -> AppError {
    AppError::SteamUnavailable(format!("Steam request failed: {err}"))
}
