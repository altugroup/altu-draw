#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# Installs the scheduled jobs as systemd timers. Run as root.
#
#   ./schedule.sh install     write and enable the timers
#   ./schedule.sh status      when each ran last and runs next
#   ./schedule.sh remove      disable and delete them
#
#   <project>-backup         every night 02:30   ./backup.sh
#   <project>-purge          every day   03:00   ./purge.sh
#   <project>-prune-logs     every day   03:30   ./prune-logs.sh
#   <project>-deletion-log   every 15 minutes    ./backup.sh --deletion-log
#
# <project> is COMPOSE_PROJECT_NAME from .env. Output goes to the journal:
#   journalctl -u <project>-backup
# Running `install` again is safe; do it after an update that adds a job.

set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_env

project=$(project_name)
[[ $project =~ ^[a-z0-9][a-z0-9_-]*$ ]] || die "COMPOSE_PROJECT_NAME has unexpected characters."
units=/etc/systemd/system
jobs=(backup purge prune-logs deletion-log)

unit() { # unit NAME DESCRIPTION COMMAND CALENDAR
  cat > "$units/$project-$1.service" <<UNIT
[Unit]
Description=Altu Draw ($project): $2
After=docker.service
Requires=docker.service

[Service]
Type=oneshot
WorkingDirectory=$SELFHOST_DIR
ExecStart=$3
UNIT
  cat > "$units/$project-$1.timer" <<UNIT
[Unit]
Description=Altu Draw ($project): $2

[Timer]
OnCalendar=$4
Persistent=true

[Install]
WantedBy=timers.target
UNIT
}

case ${1-} in
  install)
    [[ $(id -u) == 0 ]] || die "run as root."
    command -v systemctl >/dev/null || die "systemd is required (or call the scripts from cron yourself)."
    unit backup "nightly encrypted backup" "$SELFHOST_DIR/backup.sh" "*-*-* 02:30:00"
    unit purge "empty the Trash after 30 days, remove unused files" "$SELFHOST_DIR/purge.sh" "*-*-* 03:00:00"
    unit prune-logs "delete logs older than LOG_RETENTION_DAYS" "$SELFHOST_DIR/prune-logs.sh" "*-*-* 03:30:00"
    unit deletion-log "save the deletion log outside the database" "$SELFHOST_DIR/backup.sh --deletion-log" "*:0/15"
    systemctl daemon-reload
    for j in "${jobs[@]}"; do systemctl enable --now "$project-$j.timer" >/dev/null; done
    systemctl list-timers "$project-*" --no-pager
    ;;
  status)
    systemctl list-timers "$project-*" --all --no-pager
    for j in "${jobs[@]}"; do
      echo "$project-$j: last result $(systemctl show -p Result --value "$project-$j.service" 2>/dev/null || echo unknown)"
    done
    ;;
  remove)
    [[ $(id -u) == 0 ]] || die "run as root."
    for j in "${jobs[@]}"; do
      systemctl disable --now "$project-$j.timer" >/dev/null 2>&1 || true
      rm -f "$units/$project-$j.timer" "$units/$project-$j.service"
    done
    systemctl daemon-reload
    ;;
  *) sed -n '3,16p' "$0" | sed 's/^# \{0,1\}//'; exit 1 ;;
esac
