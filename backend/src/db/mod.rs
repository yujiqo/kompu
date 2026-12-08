pub mod dashboard;
pub mod goals;
pub mod library;
pub mod notes;
pub mod sessions;
pub mod sync;
pub mod users;

use sqlx::PgPool;

use crate::error::AppError;

pub async fn health(pool: &PgPool) -> Result<(), AppError> {
    sqlx::query("SELECT 1").execute(pool).await?;
    Ok(())
}
