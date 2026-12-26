#!/bin/sh
# Online backup of the SQLite database, verified, keeping the newest BACKUP_KEEP copies.
# Run from cron as a user allowed to use Docker, e.g.:  17 3 * * * /opt/hosted-push/backup.sh
set -eu
umask 077
cd "$(dirname "$0")"

env_value() { [ -f .env ] && sed -n "s/^$1=//p" .env | tail -n 1 || true; }
BACKUP_DIR=${BACKUP_DIR:-$(env_value BACKUP_DIR)}
BACKUP_DIR=${BACKUP_DIR:-./backups}
BACKUP_KEEP=${BACKUP_KEEP:-$(env_value BACKUP_KEEP)}
BACKUP_KEEP=${BACKUP_KEEP:-14}
case $BACKUP_KEEP in
  '' | *[!0-9]* | 0) echo "BACKUP_KEEP must be a positive number" >&2; exit 1 ;;
esac

mkdir -p "$BACKUP_DIR"
name="hosted-push-$(date -u +%Y%m%dT%H%M%SZ).sqlite3"
partial="$BACKUP_DIR/.$name.partial"
# Inside the container: copy via the online backup API, check the copy, stream it out, remove it.
trap 'rm -f "$partial"' EXIT
docker compose exec -T hosted-push sh -eu -c '
  copy=$(mktemp /tmp/backup.XXXXXX)
  trap "rm -f \"$copy\"" EXIT
  sqlite3 /data/hosted-push.sqlite3 ".timeout 10000" ".backup $copy"
  result=$(sqlite3 "$copy" "PRAGMA integrity_check")
  [ "$result" = ok ] || { echo "integrity check failed: $result" >&2; exit 1; }
  cat "$copy"
' >"$partial"
[ -s "$partial" ] || { echo "backup is empty" >&2; exit 1; }
mv "$partial" "$BACKUP_DIR/$name"

# Names sort by time; delete everything but the newest BACKUP_KEEP files.
ls -1 "$BACKUP_DIR"/hosted-push-*.sqlite3 | sort -r | tail -n +"$((BACKUP_KEEP + 1))" | while IFS= read -r old; do
  rm -f -- "$old"
done
echo "Backup written: $BACKUP_DIR/$name"
