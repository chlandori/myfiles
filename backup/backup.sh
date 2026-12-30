#!/usr/bin/env bash
# Mirror oCIS config and data to the backup disk, keeping replaced or deleted files for RETENTION_DAYS.
# Copies while oCIS runs, then stops it briefly for a consistent final pass.
# Usage: backup.sh [--dry-run]
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
project_dir="$(dirname "$script_dir")"
# shellcheck source=backup.conf
source "${script_dir}/backup.conf"

dry_run=0
case "${1:-}" in
  "") ;;
  --dry-run) dry_run=1 ;;
  *) echo "Usage: backup.sh [--dry-run]" >&2; exit 2 ;;
esac

log() { printf '%s %s\n' "$(date --iso-8601=seconds)" "$*"; }
die() { log "$*" >&2; exit 1; }
compose() { docker compose --project-directory "$project_dir" "$@"; }

exec 9>"$LOCK_FILE"
flock -n 9 || die "another backup is already running; exiting"

src="${SRC%/}/"

# Guard against --delete wiping the backup when a disk is missing or empty.
check_paths() {
  if [[ ! -f "${src}config/ocis.yaml" ]] || [[ -z "$(ls -A "${src}data" 2>/dev/null)" ]]; then
    die "source ${src} is missing, empty or unreadable (need config/ocis.yaml and data/); refusing to run"
  fi
  mountpoint -q "$DEST_MOUNT" || die "destination mount ${DEST_MOUNT} is not mounted; refusing to run"
  [[ -d "$DEST" ]] || die "destination ${DEST} is missing; refusing to run"
  local dest_path mount_path
  dest_path="$(realpath -e -- "$DEST")"
  mount_path="$(realpath -e -- "$DEST_MOUNT")"
  if [[ "$dest_path" != "$mount_path" && "$dest_path" != "${mount_path%/}/"* ]]; then
    die "destination ${DEST} is outside ${DEST_MOUNT}; refusing to run"
  fi
}
check_paths

current="${DEST}/current"
deleted="${DEST}/_deleted"
run_deleted="${deleted}/$(date +%F_%H%M%S)"

# Each pass has its own backup directory so the second cannot overwrite what the first preserved.
# --modify-window=-1 compares nanoseconds, catching same-size writes within one second.
mirror() {
  rsync -aHX --numeric-ids --modify-window=-1 --partial --delete --stats \
    --backup --backup-dir="${run_deleted}/$1" \
    "${@:2}" "$src" "${current}/"
}

if ((dry_run)); then
  log "dry run ${src} -> ${current}; oCIS is left running"
  mirror dry-run --dry-run
  exit 0
fi

# Fail before copying if Docker is unavailable.
compose ps --status running --quiet ocis >/dev/null || die "cannot query Docker Compose"
mkdir -p "$current" "$deleted"

log "live pass ${src} -> ${current}"
status=0
mirror live || status=$?
# 23 and 24 are expected while files change underneath rsync; the final pass must succeed fully.
if ((status != 0 && status != 23 && status != 24)); then
  die "live pass failed (rsync exit ${status})"
fi

restart_needed=0
restart_ocis() {
  if ((restart_needed)); then
    log "starting oCIS"
    compose start ocis || die "FAILED to start oCIS; run start.sh"
    restart_needed=0
  fi
}
trap restart_ocis EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

running="$(compose ps --status running --quiet ocis)"
if [[ -n "$running" ]]; then
  restart_needed=1
  log "stopping oCIS"
  compose stop ocis
fi

log "final pass ${src} -> ${current}"
check_paths
mirror final
restart_ocis

# Age comes from the directory name; rsync overwrites directory mtimes with the source's.
cutoff="$(date -d "-${RETENTION_DAYS} days" +%F)"
for dir in "$deleted"/*/; do
  name="$(basename "$dir")"
  if [[ "$name" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}_ && "${name:0:10}" < "$cutoff" ]]; then
    rm -rf -- "${deleted:?}/${name}"
  fi
done
log "backup complete"
