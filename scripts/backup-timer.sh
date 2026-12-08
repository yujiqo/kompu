#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
UNIT_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
# systemd user services don't get the login shell's PATH, so pass the dir that has pg_dump
PG_BIN="$(dirname -- "$(command -v pg_dump)")"

mkdir -p "$UNIT_DIR"

cat > "$UNIT_DIR/kompu-backup.service" <<EOF
[Unit]
Description=kompu database backup

[Service]
Type=oneshot
Environment=PATH=$PG_BIN:/run/current-system/sw/bin:/usr/bin:/bin
ExecStart=$ROOT/scripts/db-backup.sh
EOF

# persistent runs a missed backup on the next start, for example when the laptop was off at 03:00
cat > "$UNIT_DIR/kompu-backup.timer" <<EOF
[Unit]
Description=Daily kompu database backup

[Timer]
OnCalendar=*-*-* 03:00:00
Persistent=true

[Install]
WantedBy=timers.target
EOF

systemctl --user daemon-reload
systemctl --user enable --now kompu-backup.timer
systemctl --user list-timers kompu-backup.timer
