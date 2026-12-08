#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BACKUP_DIR="$ROOT/backups"
KEEP=7

DB_NAME="${KOMPU_DB_NAME:-kompu}"
DB_ROLE="${KOMPU_DB_ROLE:-kompu}"
DB_PASSWORD="${KOMPU_DB_PASSWORD:-kompu_pass}"
PGHOST="${PGHOST:-localhost}"
PGPORT="${PGPORT:-5432}"

mkdir -p "$BACKUP_DIR"
FILE="$BACKUP_DIR/$DB_NAME-$(date +%Y%m%d-%H%M%S).dump"

# dump to a .part file first, so a failed dump never looks like a finished backup
PGPASSWORD="$DB_PASSWORD" pg_dump -w -h "$PGHOST" -p "$PGPORT" -U "$DB_ROLE" -d "$DB_NAME" \
    --format=custom --file="$FILE.part"
mv "$FILE.part" "$FILE"

# the timestamp in the name sorts by age, so everything before the newest $KEEP goes
find "$BACKUP_DIR" -maxdepth 1 -name "$DB_NAME-*.dump" | sort | head -n -"$KEEP" | xargs -r rm --

echo "Backup written to $FILE"
