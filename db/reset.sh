#!/usr/bin/env bash
set -euo pipefail

DB_NAME="${KOMPU_DB_NAME:-kompu}"
DB_ROLE="${KOMPU_DB_ROLE:-kompu}"
DB_PASSWORD="${KOMPU_DB_PASSWORD:-kompu_pass}"
PGHOST="${PGHOST:-localhost}"
PGPORT="${PGPORT:-5432}"
export PGHOST PGPORT

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PSQL=(psql -X -w -h "$PGHOST" -p "$PGPORT")

echo "==> Removing database '$DB_NAME' and role '$DB_ROLE'"
"${PSQL[@]}" -d postgres \
    -v db_name="$DB_NAME" \
    -v db_role="$DB_ROLE" \
    -f "$SCRIPT_DIR/clean.sql"

echo "==> Recreating role and database"
"${PSQL[@]}" -d postgres \
    -v db_name="$DB_NAME" \
    -v db_role="$DB_ROLE" \
    -v db_password="$DB_PASSWORD" <<'PSQL'
SELECT format('CREATE ROLE %I LOGIN PASSWORD %L', :'db_role', :'db_password') \gexec
SELECT format('CREATE DATABASE %I OWNER %I', :'db_name', :'db_role') \gexec
PSQL

echo "==> Applying schema.sql"
PGPASSWORD="$DB_PASSWORD" "${PSQL[@]}" -U "$DB_ROLE" -d "$DB_NAME" \
    -v ON_ERROR_STOP=1 -f "$SCRIPT_DIR/schema.sql"

# views first, the routines read from them
for file in views triggers users sessions sync library notes goals dashboard; do
    echo "==> Applying api/$file.sql"
    PGPASSWORD="$DB_PASSWORD" "${PSQL[@]}" -U "$DB_ROLE" -d "$DB_NAME" \
        -v ON_ERROR_STOP=1 -f "$SCRIPT_DIR/api/$file.sql"
done

echo "Database reset completed."
