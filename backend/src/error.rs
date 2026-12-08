use axum::Json;
use axum::extract::rejection::JsonRejection;
use axum::http::StatusCode;
use axum::response::{IntoResponse, Response};
use serde_json::json;

#[derive(Debug, thiserror::Error)]
pub enum AppError {
    #[error("not logged in")]
    Unauthorized,
    #[error("forbidden")]
    Forbidden,
    #[error("{0}")]
    NotFound(String),
    #[error("{0}")]
    Invalid(String),
    #[error("{0}")]
    Conflict(String),
    #[error("{0}")]
    SteamUnavailable(String),
    #[error("{0}")]
    Internal(String),
}

pub fn status_for_sqlstate(code: &str) -> StatusCode {
    match code {
        "P0002" => StatusCode::NOT_FOUND,
        "22023" | "23514" | "23502" | "22P02" | "23503" => StatusCode::UNPROCESSABLE_ENTITY,
        "23505" => StatusCode::CONFLICT,
        _ => StatusCode::INTERNAL_SERVER_ERROR,
    }
}

impl From<sqlx::Error> for AppError {
    fn from(err: sqlx::Error) -> Self {
        if let sqlx::Error::Database(db_err) = &err {
            let code = db_err.code().unwrap_or_default();
            let message = db_err.message().to_string();
            match status_for_sqlstate(&code) {
                StatusCode::NOT_FOUND => return AppError::NotFound(message),
                StatusCode::UNPROCESSABLE_ENTITY => return AppError::Invalid(message),
                StatusCode::CONFLICT => return AppError::Conflict(message),
                _ => {}
            }
        }
        AppError::Internal(err.to_string())
    }
}

// so a bad body gets the same JSON error shape as everything else
impl From<JsonRejection> for AppError {
    fn from(rejection: JsonRejection) -> Self {
        AppError::Invalid(rejection.body_text())
    }
}

impl IntoResponse for AppError {
    fn into_response(self) -> Response {
        let (status, code) = match &self {
            AppError::Unauthorized => (StatusCode::UNAUTHORIZED, "unauthorized"),
            AppError::Forbidden => (StatusCode::FORBIDDEN, "forbidden"),
            AppError::NotFound(_) => (StatusCode::NOT_FOUND, "not_found"),
            AppError::Invalid(_) => (StatusCode::UNPROCESSABLE_ENTITY, "invalid"),
            AppError::Conflict(_) => (StatusCode::CONFLICT, "conflict"),
            AppError::SteamUnavailable(_) => (StatusCode::BAD_GATEWAY, "steam_unavailable"),
            AppError::Internal(_) => (StatusCode::INTERNAL_SERVER_ERROR, "internal"),
        };

        let message = match &self {
            AppError::Internal(details) => {
                tracing::error!("internal error: {details}");
                "something went wrong".to_string()
            }
            _ => self.to_string(),
        };

        let body = json!({ "error": { "code": code, "message": message } });
        (status, Json(body)).into_response()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sqlstate_mapping() {
        assert_eq!(status_for_sqlstate("P0002"), StatusCode::NOT_FOUND);
        assert_eq!(
            status_for_sqlstate("23514"),
            StatusCode::UNPROCESSABLE_ENTITY
        );
        assert_eq!(status_for_sqlstate("23505"), StatusCode::CONFLICT);
        assert_eq!(
            status_for_sqlstate("42P01"),
            StatusCode::INTERNAL_SERVER_ERROR
        );
    }
}
