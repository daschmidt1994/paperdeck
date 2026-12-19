#!/bin/sh
# Back up the Paperdeck push server (SQLite database + secret key) into a timestamped archive.
#
#   scripts/backup.sh [-d BACKUP_DIR] [-k KEEP] [-f COMPOSE_FILE] [-s SERVICE]
#
# Defaults: BACKUP_DIR=./backups  KEEP=14  COMPOSE_FILE=docker-compose.yml  SERVICE=push
# Uses the online SQLite backup API through the app CLI, so the server keeps running.
# The archive contains secrets (the encryption key): store it somewhere private.
# PostgreSQL users: use pg_dump instead (see docs/selfhosting/push-server.en.md); this script only handles SQLite.
set -eu

backup_dir=./backups
keep=14
compose_file=docker-compose.yml
service=push

usage() {
    sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'
    exit "${1:-0}"
}

while getopts "d:k:f:s:h" opt; do
    case "$opt" in
        d) backup_dir=$OPTARG ;;
        k) keep=$OPTARG ;;
        f) compose_file=$OPTARG ;;
        s) service=$OPTARG ;;
        h) usage 0 ;;
        *) usage 2 ;;
    esac
done

case "$keep" in
    '' | *[!0-9]* | 0) echo "error: -k must be a positive number" >&2; exit 2 ;;
esac
[ -f "$compose_file" ] || { echo "error: compose file not found: $compose_file" >&2; exit 2; }

umask 077
mkdir -p "$backup_dir"
stamp=$(date -u +%Y%m%dT%H%M%SZ)
target="$backup_dir/paperdeck-$stamp.tar.gz"
partial="$target.partial"

# -T: no TTY, so the binary archive on stdout is not mangled.
if ! docker compose -f "$compose_file" exec -T "$service" python -m app.cli backup - > "$partial"; then
    rm -f "$partial"
    echo "error: backup command failed (is the service running?)" >&2
    exit 1
fi

# Verify before keeping: must be a readable gzip tar with the manifest and the database.
if ! tar -tzf "$partial" 2>/dev/null | grep -qx 'paperdeck.db' || ! tar -tzf "$partial" | grep -qx 'MANIFEST.json'; then
    rm -f "$partial"
    echo "error: the backup archive is incomplete; nothing was kept" >&2
    exit 1
fi
mv "$partial" "$target"
echo "backup written: $target ($(wc -c < "$target") bytes)"

# Rotation: keep the newest $keep archives (names sort chronologically).
count=0
for f in $(ls -1 "$backup_dir"/paperdeck-*.tar.gz 2>/dev/null | sort -r); do
    count=$((count + 1))
    if [ "$count" -gt "$keep" ]; then
        rm -f -- "$f"
        echo "removed old backup: $f"
    fi
done
