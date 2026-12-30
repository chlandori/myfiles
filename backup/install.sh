#!/usr/bin/env bash
# Install or remove the myfiles backup systemd units. Usage: install.sh [--uninstall]
set -euo pipefail

backup_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
unit_dir=/etc/systemd/system
run_user="${SUDO_USER:-$(id -un)}"

if [[ $EUID -ne 0 ]]; then
  exec sudo bash "${backup_dir}/install.sh" "$@"
fi

if [[ "${1:-}" == "--uninstall" ]]; then
  systemctl disable --now myfiles-backup.timer 2>/dev/null || true
  rm -f "${unit_dir}/myfiles-backup.service" "${unit_dir}/myfiles-backup.timer"
  systemctl daemon-reload
  echo "Removed myfiles-backup units."
  exit 0
fi

if [[ "$run_user" == "root" ]]; then
  echo "Run this as the user that should own the backup (not directly as root)." >&2
  exit 1
fi

chmod +x "${backup_dir}/backup.sh"
sed -e "s|@BACKUP_DIR@|${backup_dir}|g" -e "s|@USER@|${run_user}|g" \
  "${backup_dir}/systemd/myfiles-backup.service" >"${unit_dir}/myfiles-backup.service"
install -m 0644 "${backup_dir}/systemd/myfiles-backup.timer" "${unit_dir}/myfiles-backup.timer"

systemd-analyze verify "${unit_dir}/myfiles-backup.service" "${unit_dir}/myfiles-backup.timer"
systemctl daemon-reload
systemctl enable --now myfiles-backup.timer
systemctl list-timers myfiles-backup.timer --no-pager
