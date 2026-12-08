use sqlx::PgPool;

use crate::error::AppError;

pub async fn health(pool: &PgPool) -> Result<(), AppError> {
    sqlx::query("SELECT 1").execute(pool).await?;
    Ok(())
}
