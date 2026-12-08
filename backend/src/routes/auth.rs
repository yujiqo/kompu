use std::collections::HashMap;

use axum::extract::{Query, State};
use axum::http::{HeaderMap, StatusCode, header};
use axum::response::{IntoResponse, Redirect, Response};
use axum_extra::extract::cookie::CookieJar;
use url::Url;

use crate::AppState;
use crate::auth::{self, AuthUser};
use crate::db;
use crate::error::AppError;
use crate::steam;

pub async fn login(State(state): State<AppState>, jar: CookieJar) -> Result<Response, AppError> {
    let login_state = auth::new_token()?;
    let public_url = &state.config.public_url;
    let return_to = format!("{public_url}/auth/steam/callback?state={login_state}");
    let url = Url::parse_with_params(
        auth::STEAM_OPENID_URL,
        &[
            ("openid.ns", "http://specs.openid.net/auth/2.0"),
            ("openid.mode", "checkid_setup"),
            ("openid.return_to", return_to.as_str()),
            ("openid.realm", public_url.as_str()),
            (
                "openid.identity",
                "http://specs.openid.net/auth/2.0/identifier_select",
            ),
            (
                "openid.claimed_id",
                "http://specs.openid.net/auth/2.0/identifier_select",
            ),
        ],
    )
    .map_err(|err| AppError::Internal(err.to_string()))?;

    let jar = jar.add(auth::login_cookie(login_state));
    Ok((jar, Redirect::to(url.as_str())).into_response())
}

pub async fn callback(
    State(state): State<AppState>,
    jar: CookieJar,
    headers: HeaderMap,
    Query(params): Query<HashMap<String, String>>,
) -> Response {
    let login_state = jar.get(auth::LOGIN_COOKIE).map(|c| c.value().to_string());
    // the state is single use, whatever happens next
    let jar = jar.add(auth::remove_login_cookie());

    let steam_id = match auth::verify_openid(
        &state.http,
        &state.config.public_url,
        login_state.as_deref(),
        &params,
    )
    .await
    {
        Ok(steam_id) => steam_id,
        Err(reason) => {
            tracing::warn!("login check failed: {reason}");
            return (jar, Redirect::to("/?error=login")).into_response();
        }
    };

    let user_agent = headers
        .get(header::USER_AGENT)
        .and_then(|v| v.to_str().ok());

    let result: Result<(String, bool), AppError> = async {
        let profile =
            steam::get_player_summary(&state.http, &state.config.steam_api_key, &steam_id).await?;
        let user_id = db::users::upsert_user(
            &state.pool,
            &steam_id,
            &profile.display_name,
            profile.avatar_url.as_deref(),
        )
        .await?;
        let token = auth::new_token()?;
        db::sessions::create_session(&state.pool, user_id, &auth::hash_token(&token), user_agent)
            .await?;
        let user = db::users::get_user(&state.pool, user_id).await?;
        Ok((token, user.steam_synced_at.is_some()))
    }
    .await;

    match result {
        Ok((token, synced)) => {
            let target = if synced {
                "/library.html"
            } else {
                "/sync.html"
            };
            let jar = jar.add(auth::session_cookie(token));
            (jar, Redirect::to(target)).into_response()
        }
        Err(err) => {
            tracing::error!("login failed after the openid check: {err}");
            (jar, Redirect::to("/?error=login")).into_response()
        }
    }
}

pub async fn logout(
    State(state): State<AppState>,
    user: AuthUser,
    jar: CookieJar,
) -> Result<Response, AppError> {
    db::sessions::delete_session(&state.pool, user.user_id, user.session_id).await?;
    let jar = jar.add(auth::remove_session_cookie());
    Ok((jar, StatusCode::NO_CONTENT).into_response())
}
