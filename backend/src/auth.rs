use std::collections::HashMap;

use axum::extract::{FromRequestParts, Request, State};
use axum::http::request::Parts;
use axum::http::{Method, header};
use axum::middleware::Next;
use axum::response::Response;
use axum_extra::extract::cookie::{Cookie, CookieJar, SameSite};
use base64::Engine;
use base64::engine::general_purpose::URL_SAFE_NO_PAD;
use rand::TryRng;
use rand::rngs::SysRng;
use sha2::{Digest, Sha256};
use url::Url;

use crate::AppState;
use crate::db;
use crate::error::AppError;

pub const SESSION_COOKIE: &str = "__Host-kompu_session";
pub const LOGIN_COOKIE: &str = "__Host-kompu_login";
pub const STEAM_OPENID_URL: &str = "https://steamcommunity.com/openid/login";

const CLAIMED_ID_PREFIX: &str = "https://steamcommunity.com/openid/id/";

pub fn new_token() -> Result<String, AppError> {
    let mut bytes = [0u8; 32];
    SysRng
        .try_fill_bytes(&mut bytes)
        .map_err(|err| AppError::Internal(format!("os rng failed: {err}")))?;
    Ok(URL_SAFE_NO_PAD.encode(bytes))
}

pub fn hash_token(token: &str) -> [u8; 32] {
    Sha256::digest(token.as_bytes()).into()
}

// __Host- needs Secure, Path=/ and no Domain, or the browser drops the cookie
fn cookie(name: &'static str, value: String) -> Cookie<'static> {
    Cookie::build((name, value))
        .http_only(true)
        .secure(true)
        .same_site(SameSite::Lax)
        .path("/")
        .build()
}

pub fn session_cookie(token: String) -> Cookie<'static> {
    let mut cookie = cookie(SESSION_COOKIE, token);
    cookie.set_max_age(time::Duration::days(30));
    cookie
}

pub fn login_cookie(state: String) -> Cookie<'static> {
    let mut cookie = cookie(LOGIN_COOKIE, state);
    cookie.set_max_age(time::Duration::seconds(600));
    cookie
}

pub fn remove_session_cookie() -> Cookie<'static> {
    let mut cookie = cookie(SESSION_COOKIE, String::new());
    cookie.make_removal();
    cookie
}

pub fn remove_login_cookie() -> Cookie<'static> {
    let mut cookie = cookie(LOGIN_COOKIE, String::new());
    cookie.make_removal();
    cookie
}

/// steps 2 to 4 of the login flow in ARCHITECTURE.md. the error is a reason for
/// the log only, the user never sees it
pub async fn verify_openid(
    http: &reqwest::Client,
    public_url: &str,
    login_state: Option<&str>,
    params: &HashMap<String, String>,
) -> Result<String, String> {
    let param = |name: &str| params.get(name).map(String::as_str).unwrap_or_default();

    let state = param("state");
    match login_state {
        Some(expected) if !expected.is_empty() && expected == state => {}
        Some(_) => return Err("state does not match the login cookie".to_string()),
        None => return Err("no login cookie".to_string()),
    }

    if param("openid.mode") != "id_res" {
        return Err(format!("openid.mode is {:?}", param("openid.mode")));
    }
    if param("openid.op_endpoint") != STEAM_OPENID_URL {
        return Err("wrong openid.op_endpoint".to_string());
    }
    if !return_to_matches(param("openid.return_to"), public_url, state) {
        return Err("wrong openid.return_to".to_string());
    }
    let Some(steam_id) = steam_id_from_claimed_id(param("openid.claimed_id")) else {
        return Err("wrong openid.claimed_id".to_string());
    };
    // check_authentication only vouches for the fields listed in openid.signed
    let signed: Vec<&str> = param("openid.signed").split(',').collect();
    for field in ["op_endpoint", "claimed_id", "return_to", "response_nonce"] {
        if !signed.contains(&field) {
            return Err(format!("openid.{field} is not signed"));
        }
    }

    let mut form: Vec<(&str, &str)> = params
        .iter()
        .filter(|(key, _)| key.starts_with("openid.") && *key != "openid.mode")
        .map(|(key, value)| (key.as_str(), value.as_str()))
        .collect();
    form.push(("openid.mode", "check_authentication"));

    let body = http
        .post(STEAM_OPENID_URL)
        .form(&form)
        .send()
        .await
        .and_then(|res| res.error_for_status())
        .map_err(|err| format!("check_authentication request failed: {err}"))?
        .text()
        .await
        .map_err(|err| format!("check_authentication body failed: {err}"))?;

    if !body.lines().any(|line| line.trim() == "is_valid:true") {
        return Err("steam says the assertion is not valid".to_string());
    }

    Ok(steam_id)
}

// exact match including the state, so a leaked callback url can't be
// replayed with the attacker's own login cookie
fn return_to_matches(return_to: &str, public_url: &str, state: &str) -> bool {
    return_to == format!("{public_url}/auth/steam/callback?state={state}")
}

fn steam_id_from_claimed_id(claimed_id: &str) -> Option<String> {
    let id = claimed_id.strip_prefix(CLAIMED_ID_PREFIX)?;
    if id.len() == 17 && id.bytes().all(|b| b.is_ascii_digit()) {
        Some(id.to_string())
    } else {
        None
    }
}

pub struct AuthUser {
    pub user_id: i32,
    pub session_id: i32,
}

impl FromRequestParts<AppState> for AuthUser {
    type Rejection = AppError;

    async fn from_request_parts(parts: &mut Parts, state: &AppState) -> Result<Self, AppError> {
        let jar = CookieJar::from_headers(&parts.headers);
        let Some(cookie) = jar.get(SESSION_COOKIE) else {
            return Err(AppError::Unauthorized);
        };
        match db::sessions::get_session_user(&state.pool, &hash_token(cookie.value())).await? {
            Some((session_id, user_id)) => Ok(AuthUser {
                user_id,
                session_id,
            }),
            None => Err(AppError::Unauthorized),
        }
    }
}

pub async fn require_same_origin(
    State(state): State<AppState>,
    req: Request,
    next: Next,
) -> Result<Response, AppError> {
    let safe = matches!(*req.method(), Method::GET | Method::HEAD | Method::OPTIONS);
    if !safe {
        let origin = req
            .headers()
            .get(header::ORIGIN)
            .and_then(|v| v.to_str().ok());
        if !same_origin(origin, &state.config.public_url) {
            return Err(AppError::Forbidden);
        }
    }
    Ok(next.run(req).await)
}

fn same_origin(origin: Option<&str>, public_url: &str) -> bool {
    let (Some(origin), Ok(public)) = (origin, Url::parse(public_url)) else {
        return false;
    };
    match Url::parse(origin) {
        // a browser sends "null" for opaque origins, which doesn't parse
        Ok(origin) => origin.origin() == public.origin(),
        Err(_) => false,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const PUBLIC_URL: &str = "http://localhost:3000";

    #[test]
    fn tokens() {
        let a = new_token().unwrap();
        let b = new_token().unwrap();
        assert_ne!(a, b);
        assert_eq!(a.len(), 43);
        assert_eq!(hash_token(&a), hash_token(&a));
        assert_ne!(hash_token(&a), hash_token(&b));
        assert_eq!(hash_token(&a).len(), 32);
    }

    #[test]
    fn claimed_id() {
        let id = |s: &str| steam_id_from_claimed_id(s);
        assert_eq!(
            id("https://steamcommunity.com/openid/id/76561197960287930").as_deref(),
            Some("76561197960287930")
        );
        assert_eq!(id("https://evil.com/openid/id/76561197960287930"), None);
        assert_eq!(
            id("https://steamcommunity.com.evil.com/openid/id/76561197960287930"),
            None
        );
        assert_eq!(
            id("http://steamcommunity.com/openid/id/76561197960287930"),
            None
        );
        assert_eq!(
            id("https://steamcommunity.com/openid/id/7656119796028793"),
            None
        );
        assert_eq!(
            id("https://steamcommunity.com/openid/id/765611979602879301"),
            None
        );
        assert_eq!(
            id("https://steamcommunity.com/openid/id/76561197960287930/"),
            None
        );
        assert_eq!(
            id("https://steamcommunity.com/openid/id/76561197960287930x"),
            None
        );
        assert_eq!(
            id("https://steamcommunity.com/openid/id/7656119796028793x"),
            None
        );
    }

    #[test]
    fn return_to() {
        let ok = "http://localhost:3000/auth/steam/callback?state=abc";
        assert!(return_to_matches(ok, PUBLIC_URL, "abc"));
        assert!(!return_to_matches(ok, PUBLIC_URL, "xyz"));
        assert!(!return_to_matches(
            "http://evil.com/auth/steam/callback?state=abc",
            PUBLIC_URL,
            "abc"
        ));
        assert!(!return_to_matches(
            "http://localhost:3001/auth/steam/callback?state=abc",
            PUBLIC_URL,
            "abc"
        ));
        assert!(!return_to_matches(
            "http://localhost:3000/auth/steam/other?state=abc",
            PUBLIC_URL,
            "abc"
        ));
    }

    #[test]
    fn origin() {
        assert!(same_origin(Some("http://localhost:3000"), PUBLIC_URL));
        assert!(!same_origin(None, PUBLIC_URL));
        assert!(!same_origin(Some("null"), PUBLIC_URL));
        assert!(!same_origin(Some("http://localhost:3001"), PUBLIC_URL));
        assert!(!same_origin(Some("http://evil.com:3000"), PUBLIC_URL));
        assert!(!same_origin(Some("https://localhost:3000"), PUBLIC_URL));
    }
}
