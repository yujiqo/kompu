use std::collections::HashMap;

use chrono::NaiveDate;
use reqwest::{Client, StatusCode};
use serde::Deserialize;
use serde::de::DeserializeOwned;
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

#[derive(Debug, PartialEq)]
pub enum SteamError {
    PrivateLibrary,
    NoStats,
    RateLimited,
    Failed(String),
}

impl From<SteamError> for AppError {
    fn from(err: SteamError) -> Self {
        match err {
            SteamError::PrivateLibrary => AppError::Invalid(
                "Your Steam game details are private. In Steam, open your Profile, then \
                 Edit Profile, Privacy Settings, and set Game details to Public. Then sync \
                 again."
                    .to_string(),
            ),
            SteamError::NoStats => {
                AppError::SteamUnavailable("Steam has no stats for this game".to_string())
            }
            SteamError::RateLimited => {
                AppError::SteamUnavailable("Steam rate limit reached, try again later".to_string())
            }
            SteamError::Failed(message) => AppError::SteamUnavailable(message),
        }
    }
}

async fn get_text(http: &Client, url: Url) -> Result<(StatusCode, String), SteamError> {
    // without_url: web api urls contain the api key, and reqwest errors print it
    let res = http.get(url).send().await.map_err(|err| {
        SteamError::Failed(format!("Steam request failed: {}", err.without_url()))
    })?;
    let status = res.status();
    if status == StatusCode::TOO_MANY_REQUESTS {
        return Err(SteamError::RateLimited);
    }
    let body = res.text().await.map_err(|err| {
        SteamError::Failed(format!("Steam request failed: {}", err.without_url()))
    })?;
    Ok((status, body))
}

fn check_status(status: StatusCode) -> Result<(), SteamError> {
    if status.is_success() {
        Ok(())
    } else {
        Err(SteamError::Failed(format!("Steam answered {status}")))
    }
}

fn parse<T: DeserializeOwned>(body: &str) -> Result<T, SteamError> {
    serde_json::from_str(body)
        .map_err(|err| SteamError::Failed(format!("unexpected Steam response: {err}")))
}

fn web_api_url(path: &str, params: &[(&str, &str)]) -> Result<Url, SteamError> {
    let mut url = Url::parse("https://api.steampowered.com/")
        .and_then(|base| base.join(path))
        .map_err(|err| SteamError::Failed(err.to_string()))?;
    url.query_pairs_mut().extend_pairs(params);
    Ok(url)
}

#[derive(Debug, Deserialize)]
pub struct OwnedGame {
    pub appid: u32,
    #[serde(default)]
    pub name: String,
    #[serde(default)]
    pub playtime_forever: u64,
    #[serde(default)]
    pub rtime_last_played: i64,
}

#[derive(Deserialize)]
struct OwnedGamesResponse {
    response: OwnedGamesBody,
}

#[derive(Deserialize)]
struct OwnedGamesBody {
    game_count: Option<u32>,
    #[serde(default)]
    games: Vec<OwnedGame>,
}

pub async fn get_owned_games(
    http: &Client,
    key: &str,
    steam_id: &str,
) -> Result<Vec<OwnedGame>, SteamError> {
    let url = web_api_url(
        "IPlayerService/GetOwnedGames/v1/",
        &[
            ("key", key),
            ("steamid", steam_id),
            ("include_appinfo", "1"),
            ("include_played_free_games", "1"),
        ],
    )?;
    let (status, body) = get_text(http, url).await?;
    check_status(status)?;
    parse_owned_games(&body)
}

fn parse_owned_games(body: &str) -> Result<Vec<OwnedGame>, SteamError> {
    let body: OwnedGamesResponse = parse(body)?;
    // a private profile or private game details answer {"response": {}}
    if body.response.game_count.is_none() {
        return Err(SteamError::PrivateLibrary);
    }
    Ok(body.response.games)
}

#[derive(Debug, Deserialize)]
pub struct SchemaAchievement {
    pub name: String,
    #[serde(rename = "displayName", default)]
    pub display_name: Option<String>,
    #[serde(default)]
    pub description: Option<String>,
    #[serde(default)]
    pub hidden: u8,
    #[serde(default)]
    pub icon: Option<String>,
    #[serde(default)]
    pub icongray: Option<String>,
}

#[derive(Deserialize)]
struct SchemaResponse {
    #[serde(default)]
    game: SchemaGame,
}

#[derive(Default, Deserialize)]
struct SchemaGame {
    #[serde(rename = "availableGameStats", default)]
    stats: SchemaStats,
}

#[derive(Default, Deserialize)]
struct SchemaStats {
    #[serde(default)]
    achievements: Vec<SchemaAchievement>,
}

pub async fn get_schema_for_game(
    http: &Client,
    key: &str,
    app_id: u32,
) -> Result<Vec<SchemaAchievement>, SteamError> {
    let app_id = app_id.to_string();
    let url = web_api_url(
        "ISteamUserStats/GetSchemaForGame/v2/",
        &[("key", key), ("appid", &app_id), ("l", "english")],
    )?;
    let (status, body) = get_text(http, url).await?;
    check_status(status)?;
    parse_schema(&body)
}

fn parse_schema(body: &str) -> Result<Vec<SchemaAchievement>, SteamError> {
    let body: SchemaResponse = parse(body)?;
    let mut achievements = body.game.stats.achievements;
    for achievement in &mut achievements {
        achievement.icon = achievement.icon.take().map(icon_url);
        achievement.icongray = achievement.icongray.take().map(icon_url);
    }
    Ok(achievements)
}

// the schema still returns steamcdn-a.akamaihd.net/steamcommunity/public/images/apps/ urls,
// which answer 404 for newer games. the same files are on shared.fastly.steamstatic.com
fn icon_url(url: String) -> String {
    match url.split_once("/steamcommunity/public/images/apps/") {
        Some((_, rest)) => {
            format!("https://shared.fastly.steamstatic.com/community_assets/images/apps/{rest}")
        }
        None => url,
    }
}

#[derive(Debug, Deserialize)]
pub struct PlayerAchievement {
    pub apiname: String,
    #[serde(default)]
    pub achieved: u8,
    #[serde(default)]
    pub unlocktime: i64,
}

#[derive(Deserialize)]
struct PlayerAchievementsResponse {
    playerstats: PlayerStats,
}

#[derive(Deserialize)]
struct PlayerStats {
    #[serde(default)]
    success: bool,
    #[serde(default)]
    error: Option<String>,
    #[serde(default)]
    achievements: Vec<PlayerAchievement>,
}

pub async fn get_player_achievements(
    http: &Client,
    key: &str,
    steam_id: &str,
    app_id: u32,
) -> Result<Vec<PlayerAchievement>, SteamError> {
    let app_id = app_id.to_string();
    let url = web_api_url(
        "ISteamUserStats/GetPlayerAchievements/v1/",
        &[("key", key), ("steamid", steam_id), ("appid", &app_id)],
    )?;
    let (status, body) = get_text(http, url).await?;
    parse_player_achievements(status, &body)
}

fn parse_player_achievements(
    status: StatusCode,
    body: &str,
) -> Result<Vec<PlayerAchievement>, SteamError> {
    // games without stats answer 400 with "Requested app has no stats"
    if status == StatusCode::BAD_REQUEST && body.contains("no stats") {
        return Err(SteamError::NoStats);
    }
    check_status(status)?;
    let body: PlayerAchievementsResponse = parse(body)?;
    if !body.playerstats.success {
        let error = body.playerstats.error.unwrap_or_default();
        return Err(SteamError::Failed(format!(
            "Steam refused the achievements: {error}"
        )));
    }
    Ok(body.playerstats.achievements)
}

#[derive(Debug, Default, PartialEq)]
pub struct GameMetadata {
    pub developer: Option<String>,
    pub release_date: Option<NaiveDate>,
    pub release_date_raw: Option<String>,
    pub genres: Vec<String>,
    pub platforms: Vec<String>,
}

#[derive(Deserialize)]
struct AppDetailsEntry {
    #[serde(default)]
    success: bool,
    data: Option<AppDetailsData>,
}

#[derive(Deserialize)]
struct AppDetailsData {
    #[serde(default)]
    developers: Vec<String>,
    #[serde(default)]
    genres: Vec<AppDetailsGenre>,
    release_date: Option<AppDetailsReleaseDate>,
    #[serde(default)]
    platforms: AppDetailsPlatforms,
}

#[derive(Deserialize)]
struct AppDetailsGenre {
    description: String,
}

#[derive(Deserialize)]
struct AppDetailsReleaseDate {
    #[serde(default)]
    date: String,
}

#[derive(Default, Deserialize)]
struct AppDetailsPlatforms {
    #[serde(default)]
    windows: bool,
    #[serde(default)]
    mac: bool,
    #[serde(default)]
    linux: bool,
}

/// `None` when the store answers `success: false`, for example for removed apps
pub async fn get_app_details(
    http: &Client,
    app_id: i32,
) -> Result<Option<GameMetadata>, SteamError> {
    let mut url = Url::parse("https://store.steampowered.com/api/appdetails")
        .map_err(|err| SteamError::Failed(err.to_string()))?;
    url.query_pairs_mut()
        .append_pair("appids", &app_id.to_string())
        .append_pair("l", "english");
    let (status, body) = get_text(http, url).await?;
    check_status(status)?;
    parse_app_details(app_id, &body)
}

fn parse_app_details(app_id: i32, body: &str) -> Result<Option<GameMetadata>, SteamError> {
    let mut body: HashMap<String, AppDetailsEntry> = parse(body)?;
    let entry = body
        .remove(&app_id.to_string())
        .ok_or_else(|| SteamError::Failed(format!("Steam store has no entry for {app_id}")))?;
    let data = match entry.data {
        Some(data) if entry.success => data,
        _ => return Ok(None),
    };

    let developer = Some(data.developers.join(", ")).filter(|d| !d.trim().is_empty());
    let release_date_raw = data
        .release_date
        .map(|r| r.date.trim().to_string())
        .filter(|d| !d.is_empty());
    let release_date = release_date_raw.as_deref().and_then(parse_release_date);
    let genres = data.genres.into_iter().map(|g| g.description).collect();
    let platforms = [
        (data.platforms.windows, "Windows"),
        (data.platforms.mac, "macOS"),
        (data.platforms.linux, "Linux"),
    ]
    .into_iter()
    .filter(|(supported, _)| *supported)
    .map(|(_, name)| name.to_string())
    .collect();

    Ok(Some(GameMetadata {
        developer,
        release_date,
        release_date_raw,
        genres,
        platforms,
    }))
}

// the store also sends "Q3 2025", "Coming soon" and similar, those stay raw only
fn parse_release_date(raw: &str) -> Option<NaiveDate> {
    NaiveDate::parse_from_str(raw, "%d %b, %Y")
        .or_else(|_| NaiveDate::parse_from_str(raw, "%b %d, %Y"))
        .ok()
}

/// image paths relative to `https://shared.cloudflare.steamstatic.com/store_item_assets/`
#[derive(Debug, PartialEq)]
pub struct StoreAssets {
    pub app_id: i32,
    pub poster_path: Option<String>,
    pub header_path: Option<String>,
}

#[derive(Deserialize)]
struct StoreItemsResponse {
    response: StoreItemsBody,
}

#[derive(Deserialize)]
struct StoreItemsBody {
    #[serde(default)]
    store_items: Vec<StoreItem>,
}

#[derive(Deserialize)]
struct StoreItem {
    // an unknown app comes back with appid 0, only id stays the requested one
    id: i32,
    assets: Option<StoreItemAssets>,
}

#[derive(Deserialize)]
struct StoreItemAssets {
    asset_url_format: String,
    library_capsule: Option<String>,
    header: Option<String>,
}

/// newer apps keep each image in a hash folder, so the path can't be built from
/// the app id. `GetItems` takes many ids at once and needs no api key
pub async fn get_store_assets(
    http: &Client,
    app_ids: &[i32],
) -> Result<Vec<StoreAssets>, SteamError> {
    let input = serde_json::json!({
        "ids": app_ids.iter().map(|id| serde_json::json!({ "appid": id })).collect::<Vec<_>>(),
        "context": { "language": "english", "country_code": "US" },
        "data_request": { "include_assets": true },
    });
    let url = web_api_url(
        "IStoreBrowseService/GetItems/v1/",
        &[("input_json", &input.to_string())],
    )?;
    let (status, body) = get_text(http, url).await?;
    check_status(status)?;
    parse_store_assets(&body)
}

fn parse_store_assets(body: &str) -> Result<Vec<StoreAssets>, SteamError> {
    let body: StoreItemsResponse = parse(body)?;
    let assets = body
        .response
        .store_items
        .into_iter()
        .filter_map(|item| {
            let StoreItemAssets {
                asset_url_format,
                library_capsule,
                header,
            } = item.assets?;
            // the format is like "steam/apps/620/${FILENAME}?t=1790187113"
            if !asset_url_format.contains("${FILENAME}") {
                return None;
            }
            let path = |file: Option<String>| {
                file.filter(|f| !f.is_empty())
                    .map(|f| asset_url_format.replace("${FILENAME}", &f))
            };
            Some(StoreAssets {
                app_id: item.id,
                poster_path: path(library_capsule),
                header_path: path(header),
            })
        })
        .collect();
    Ok(assets)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn fixture(name: &str) -> String {
        let path = format!("{}/fixtures/steam/{name}", env!("CARGO_MANIFEST_DIR"));
        std::fs::read_to_string(&path).unwrap_or_else(|err| panic!("{path}: {err}"))
    }

    #[test]
    fn owned_games() {
        let games = parse_owned_games(&fixture("owned_games.json")).unwrap();
        assert_eq!(games.len(), 3);
        assert_eq!(games[0].appid, 220);
        assert_eq!(games[0].name, "Half-Life 2");
        assert_eq!(games[0].playtime_forever, 754);
        assert_eq!(games[0].rtime_last_played, 1733616000);
        assert_eq!(games[1].rtime_last_played, 0);

        assert!(
            parse_owned_games(&fixture("owned_games_empty.json"))
                .unwrap()
                .is_empty()
        );
        assert_eq!(
            parse_owned_games(&fixture("owned_games_private.json")).unwrap_err(),
            SteamError::PrivateLibrary
        );
    }

    #[test]
    fn schema() {
        let achievements = parse_schema(&fixture("schema.json")).unwrap();
        assert_eq!(achievements.len(), 2);
        assert_eq!(achievements[0].name, "PORTAL_GET_PORTALGUN");
        assert_eq!(achievements[0].display_name.as_deref(), Some("Lab Rat"));
        assert_eq!(achievements[1].hidden, 1);
        assert_eq!(achievements[1].description, None);
        assert_eq!(
            achievements[0].icon.as_deref(),
            Some("https://shared.fastly.steamstatic.com/community_assets/images/apps/400/a.jpg")
        );
        assert_eq!(
            achievements[0].icongray.as_deref(),
            Some(
                "https://shared.fastly.steamstatic.com/community_assets/images/apps/400/a_gray.jpg"
            )
        );

        assert!(
            parse_schema(&fixture("schema_no_achievements.json"))
                .unwrap()
                .is_empty()
        );
        assert!(
            parse_schema(&fixture("schema_empty.json"))
                .unwrap()
                .is_empty()
        );
    }

    #[test]
    fn player_achievements() {
        let achievements =
            parse_player_achievements(StatusCode::OK, &fixture("player_achievements.json"))
                .unwrap();
        assert_eq!(achievements.len(), 2);
        assert_eq!(achievements[0].achieved, 1);
        assert_eq!(achievements[0].unlocktime, 1733616000);

        let no_stats = fixture("player_achievements_no_stats.json");
        assert_eq!(
            parse_player_achievements(StatusCode::BAD_REQUEST, &no_stats).unwrap_err(),
            SteamError::NoStats
        );
        assert!(matches!(
            parse_player_achievements(StatusCode::FORBIDDEN, "{}"),
            Err(SteamError::Failed(_))
        ));
    }

    #[test]
    fn app_details() {
        let metadata = parse_app_details(400, &fixture("app_details.json"))
            .unwrap()
            .unwrap();
        assert_eq!(
            metadata,
            GameMetadata {
                developer: Some("Valve".to_string()),
                release_date: NaiveDate::from_ymd_opt(2007, 10, 10),
                release_date_raw: Some("10 Oct, 2007".to_string()),
                genres: vec!["Action".to_string(), "Adventure".to_string()],
                platforms: vec![
                    "Windows".to_string(),
                    "macOS".to_string(),
                    "Linux".to_string()
                ],
            }
        );

        let coming_soon = parse_app_details(999, &fixture("app_details_coming_soon.json"))
            .unwrap()
            .unwrap();
        assert_eq!(coming_soon.developer, None);
        assert_eq!(coming_soon.release_date, None);
        assert_eq!(coming_soon.release_date_raw.as_deref(), Some("Coming soon"));
        assert!(coming_soon.genres.is_empty());
        assert_eq!(coming_soon.platforms, vec!["Windows".to_string()]);

        assert_eq!(
            parse_app_details(123, &fixture("app_details_failed.json")).unwrap(),
            None
        );
        assert!(parse_app_details(400, &fixture("app_details_failed.json")).is_err());
    }

    #[test]
    fn release_dates() {
        let date = |y, m, d| NaiveDate::from_ymd_opt(y, m, d);
        assert_eq!(parse_release_date("15 Jan, 2025"), date(2025, 1, 15));
        assert_eq!(parse_release_date("5 Jan, 2025"), date(2025, 1, 5));
        assert_eq!(parse_release_date("Jan 15, 2025"), date(2025, 1, 15));
        assert_eq!(parse_release_date("Q3 2025"), None);
        assert_eq!(parse_release_date("Coming soon"), None);
        assert_eq!(parse_release_date("2025"), None);
    }

    #[test]
    fn store_assets() {
        let assets = parse_store_assets(&fixture("store_items.json")).unwrap();
        assert_eq!(
            assets,
            vec![
                StoreAssets {
                    app_id: 4564320,
                    poster_path: Some(
                        "steam/apps/4564320/851a47563cf1f19df6159fb2ca9327e0b11e9e51/\
                         library_capsule.jpg?t=1783916236"
                            .to_string()
                    ),
                    header_path: Some(
                        "steam/apps/4564320/996a945515a1a66c326b0be5edd79991536d81e7/\
                         header.jpg?t=1783916236"
                            .to_string()
                    ),
                },
                StoreAssets {
                    app_id: 105600,
                    poster_path: Some(
                        "steam/apps/105600/library_600x900.jpg?t=1792530636".to_string()
                    ),
                    header_path: Some("steam/apps/105600/header.jpg?t=1792530636".to_string()),
                },
            ]
        );
    }
}
