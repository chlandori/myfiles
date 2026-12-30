#!/usr/bin/env bash
# Prepare the host for backups: install tools, check the source and create the destination.
# Usage: setup.sh (run as the user that will own the backup; uses sudo)
set -euo pipefail

backup_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
project_dir="$(dirname "$backup_dir")"

if [[ $EUID -ne 0 ]]; then
  exec sudo bash "${backup_dir}/setup.sh" "$@"
fi

die() { echo "$*" >&2; exit 1; }

run_user="${SUDO_USER:-root}"
[[ "$run_user" != "root" ]] || die "Run this as the user that should own the backup (not directly as root)."

# shellcheck source=backup.conf
source "${backup_dir}/backup.conf"

packages=()
command -v rsync >/dev/null || packages+=(rsync)
command -v setfattr >/dev/null || packages+=(attr)
if ((${#packages[@]})); then
  apt-get update
  apt-get install -y "${packages[@]}"
fi

[[ -f "${project_dir}/.env" ]] || die "Create ${project_dir}/.env first (see README)."

compose() { runuser -u "$run_user" -- docker compose --project-directory "$project_dir" "$@"; }
compose ps --quiet >/dev/null || die "${run_user} cannot use Docker Compose here; check docker group membership and .env."

src="${SRC%/}"
compose_env="$(compose config --environment)"
for pair in OCIS_CONFIG_DIR:config OCIS_DATA_DIR:data; do
  variable="${pair%:*}"
  expected="${src}/${pair#*:}"
  actual="$(sed -n "s/^${variable}=//p" <<<"$compose_env")"
  [[ "$(realpath -m -- "$actual")" == "$(realpath -m -- "$expected")" ]] ||
    die "${variable} is '${actual}' but backup.conf expects '${expected}'."
done
[[ -f "${src}/config/ocis.yaml" ]] || die "${src}/config/ocis.yaml not found; mount the disk and start the stack once."
[[ -d "${src}/data" ]] || die "${src}/data not found."

mountpoint -q "$DEST_MOUNT" || die "${DEST_MOUNT} is not mounted."
mount_path="$(realpath -e -- "$DEST_MOUNT")"
[[ "$(realpath -m -- "$DEST")" == "${mount_path%/}/"* ]] || die "DEST ${DEST} must be a directory inside ${DEST_MOUNT}."
install -d -m 700 -o "$run_user" -g "$(id -gn "$run_user")" "$DEST"

# oCIS stores metadata in user extended attributes; the backup disk must keep them.
probe="$(runuser -u "$run_user" -- mktemp "${DEST}/.xattr-test.XXXXXX")" ||
  die "${run_user} cannot write to ${DEST}; check access to its parent directories."
trap 'rm -f -- "$probe"' EXIT
runuser -u "$run_user" -- setfattr -n user.myfiles_test -v 1 "$probe" ||
  die "${DEST} does not support user extended attributes; use ext4 or XFS."

echo "Backup prerequisites are ready. Next: bash ${backup_dir}/install.sh"
