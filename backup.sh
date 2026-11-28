#!/usr/bin/env bash
# Nightly Postgres backup for the production stack. Run on the host from cron, e.g.
#
#   15 3 * * * /home/<user>/site/backup.sh >> /var/log/site-backup.log 2>&1
#
# Dumps both databases (pg_dump custom format, restorable with pg_restore) into $BACKUP_DIR, keeps
# $BACKUP_KEEP_DAYS days locally, and optionally:
#   BACKUP_RCLONE_REMOTE   e.g. "b2:my-bucket/site" - copies the dumps off the server with rclone
#   BACKUP_HEARTBEAT_URL   e.g. a healthchecks.io ping URL - pinged on success, ".../fail" on failure
# Settings can live in .env next to this script (it is read for these variables only).
#
# Restore one dump:
#   docker compose exec -T be-postgres pg_restore -U admin -d site --clean --if-exists < site-<ts>.dump
set -euo pipefail

SITE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SITE_DIR"

env_value() { # read one variable from .env without sourcing (and executing) the whole file
  [[ -f .env ]] && sed -n "s/^$1=//p" .env | tail -n1 | sed 's/^["'\'']//; s/["'\'']$//'
}
BACKUP_DIR="${BACKUP_DIR:-$(env_value BACKUP_DIR)}"; BACKUP_DIR="${BACKUP_DIR:-$HOME/site-backups}"
BACKUP_KEEP_DAYS="${BACKUP_KEEP_DAYS:-$(env_value BACKUP_KEEP_DAYS)}"; BACKUP_KEEP_DAYS="${BACKUP_KEEP_DAYS:-14}"
BACKUP_RCLONE_REMOTE="${BACKUP_RCLONE_REMOTE:-$(env_value BACKUP_RCLONE_REMOTE)}"
BACKUP_HEARTBEAT_URL="${BACKUP_HEARTBEAT_URL:-$(env_value BACKUP_HEARTBEAT_URL)}"

ping_heartbeat() { # ping_heartbeat [suffix]
  [[ -n "$BACKUP_HEARTBEAT_URL" ]] && curl -fsS -m 10 --retry 3 -o /dev/null "$BACKUP_HEARTBEAT_URL$1" || true
}
trap 'echo "[backup] FAILED"; ping_heartbeat /fail' ERR

ts="$(date -u +%Y%m%dT%H%M%SZ)"
mkdir -p "$BACKUP_DIR"
chmod 700 "$BACKUP_DIR"

dump() { # dump <service> <database>
  local tmp="$BACKUP_DIR/.$2-$ts.dump.tmp" out="$BACKUP_DIR/$2-$ts.dump"
  docker compose exec -T "$1" pg_dump -U admin -d "$2" -Fc > "$tmp"
  [[ -s "$tmp" ]] || { echo "[backup] empty dump for $2"; return 1; }
  mv "$tmp" "$out" # only complete dumps get the final name
  echo "[backup] $out ($(du -h "$out" | cut -f1))"
}

dump be-postgres site
dump kc-postgres keycloak

find "$BACKUP_DIR" -maxdepth 1 -name '*.dump' -mtime +"$BACKUP_KEEP_DAYS" -delete
find "$BACKUP_DIR" -maxdepth 1 -name '.*.dump.tmp' -delete

if [[ -n "$BACKUP_RCLONE_REMOTE" ]]; then
  # copy, not sync: a wiped local directory must not wipe the off-site copies; prune those with bucket lifecycle rules
  rclone copy "$BACKUP_DIR" "$BACKUP_RCLONE_REMOTE" --include '*.dump'
  echo "[backup] copied to $BACKUP_RCLONE_REMOTE"
fi

ping_heartbeat ""
echo "[backup] done"
