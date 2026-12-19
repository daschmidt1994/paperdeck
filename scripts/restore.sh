#!/bin/sh
# Restore a Paperdeck push server backup created by scripts/backup.sh.
#
#   scripts/restore.sh [-f COMPOSE_FILE] [-s SERVICE] [-y] BACKUP_FILE
#
# Stops the service, restores database and key into the data volume, starts the service again.
# The previous database is kept next to it as paperdeck.db.pre-restore-<timestamp>.
# -y skips the confirmation question.
set -eu

compose_file=docker-compose.yml
service=push
assume_yes=0

usage() {
    sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'
    exit "${1:-0}"
}

while getopts "f:s:yh" opt; do
    case "$opt" in
        f) compose_file=$OPTARG ;;
        s) service=$OPTARG ;;
        y) assume_yes=1 ;;
        h) usage 0 ;;
        *) usage 2 ;;
    esac
done
shift $((OPTIND - 1))
[ $# -eq 1 ] || usage 2
backup=$1

[ -f "$compose_file" ] || { echo "error: compose file not found: $compose_file" >&2; exit 2; }
[ -f "$backup" ] || { echo "error: backup file not found: $backup" >&2; exit 2; }

# Verify the archive before touching anything.
members=$(tar -tzf "$backup" 2>/dev/null) || { echo "error: not a readable .tar.gz archive: $backup" >&2; exit 1; }
for need in MANIFEST.json paperdeck.db; do
    printf '%s\n' "$members" | grep -qx "$need" || { echo "error: archive is missing $need" >&2; exit 1; }
done

if [ "$assume_yes" -ne 1 ]; then
    printf 'This replaces the current database of service "%s" with %s. Continue? [y/N] ' "$service" "$backup"
    read -r answer
    case "$answer" in y | Y | yes | YES) ;; *) echo "aborted"; exit 1 ;; esac
fi

echo "stopping $service ..."
docker compose -f "$compose_file" stop "$service"

# A stopped container can still be used with `run`; the restore command validates checksums and the database
# integrity itself and aborts without changes if the archive is damaged. `run --rm` bypasses the image's CMD
# (which would start the server) because we pass an explicit command.
if docker compose -f "$compose_file" run --rm -T --no-deps "$service" python -m app.cli restore - < "$backup"; then
    echo "restore finished"
else
    echo "error: restore failed; the previous data is unchanged. Starting the service again." >&2
    docker compose -f "$compose_file" start "$service" || true
    exit 1
fi

echo "starting $service ..."
docker compose -f "$compose_file" start "$service"
echo "done. Check the admin UI and 'docker compose -f $compose_file logs $service'."
