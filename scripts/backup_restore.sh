#!/usr/bin/env bash
# Логічне копіювання Supabase PostgreSQL і тестове відновлення.
# Використання:
#   DATABASE_URL='postgresql://...' ./scripts/backup_restore.sh
#   або Supabase CLI: supabase db dump --db-url "$DATABASE_URL" -f backup.sql
# Для pg_dump потрібне встановлене клієнтське ПЗ сумісної версії.
set -euo pipefail

: "${DATABASE_URL:?Set DATABASE_URL to the database connection string}"
BACKUP_FILE="${BACKUP_FILE:-technomart_$(date +%Y%m%d_%H%M%S).dump}"
RESTORE_DB_URL="${RESTORE_DB_URL:-}"

pg_dump "$DATABASE_URL" --format=custom --compress=6 --file="$BACKUP_FILE"
echo "Backup created: $BACKUP_FILE"

if [[ -n "$RESTORE_DB_URL" ]]; then
  pg_restore --dbname="$RESTORE_DB_URL" --no-owner --clean --if-exists "$BACKUP_FILE"
  echo "Restore completed to RESTORE_DB_URL. Verify tables and row counts."
else
  echo "Restore test not run: set RESTORE_DB_URL to a disposable empty test database."
  echo "Example: pg_restore --dbname=TEST_DATABASE_URL --no-owner '$BACKUP_FILE'"
fi
