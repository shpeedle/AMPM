#!/usr/bin/env bash
# Set up restic on this machine.
#
#   bin/setup.sh            install restic, save R2 credentials, create the repo if it's new
#   bin/setup.sh --timers   also install the daily backup and weekly prune timers
#
# On a fresh machine, run it WITHOUT --timers, run bin/restore.sh, then run it with --timers.
# If a timer fired first, it would take a snapshot of the empty home folder.
set -euo pipefail
source "$(dirname "$0")/lib.sh"

install_restic() {
  if command -v restic >/dev/null; then
    echo "restic already installed: $(restic version)"
    return
  fi
  echo "Installing restic to ~/.local/bin ..."
  local get tmp v base
  if command -v curl >/dev/null; then get="curl -fsSL -o"; else get="wget -qO"; fi
  tmp="$(mktemp -d)"
  $get "$tmp/latest.json" https://api.github.com/repos/restic/restic/releases/latest
  v="$(grep -m1 '"tag_name"' "$tmp/latest.json" | sed -E 's/.*"v([^"]+)".*/\1/')"
  base="https://github.com/restic/restic/releases/download/v$v"
  $get "$tmp/restic_${v}_linux_amd64.bz2" "$base/restic_${v}_linux_amd64.bz2"
  $get "$tmp/SHA256SUMS" "$base/SHA256SUMS"
  (cd "$tmp" && grep "restic_${v}_linux_amd64.bz2" SHA256SUMS | sha256sum -c -)
  bunzip2 "$tmp/restic_${v}_linux_amd64.bz2"
  mkdir -p "$HOME/.local/bin"
  install -m 755 "$tmp/restic_${v}_linux_amd64" "$HOME/.local/bin/restic"
  rm -rf "$tmp"
  restic version
}

write_config() {
  if [[ -f "$RESTIC_CONF/env" ]]; then
    echo "Using existing config in $RESTIC_CONF (delete it to start over)"
    return
  fi
  echo
  echo "Cloudflare R2 details (Dashboard > R2 > your bucket / Manage API tokens):"
  local account bucket key secret name pw pw2
  read -rp "  Account ID: " account
  read -rp "  Bucket name: " bucket
  read -rp "  Access Key ID: " key
  read -rsp "  Secret Access Key: " secret; echo
  read -rp "  Backup name [main]: " name; name="${name:-main}"
  echo
  echo "Restic repository password. Use the same one on every machine."
  echo "Store it in a password manager: if you lose it, the backup can't be recovered."
  while true; do
    read -rsp "  Password: " pw; echo
    read -rsp "  Again:    " pw2; echo
    [[ -n "$pw" && "$pw" == "$pw2" ]] && break
    echo "  Passwords were empty or didn't match, try again."
  done

  mkdir -p "$RESTIC_CONF"; chmod 700 "$RESTIC_CONF"
  (umask 077
   printf '%s\n' "$pw" > "$RESTIC_CONF/password"
   cat > "$RESTIC_CONF/env" <<EOF
RESTIC_REPOSITORY=s3:https://$account.r2.cloudflarestorage.com/$bucket
AWS_ACCESS_KEY_ID=$key
AWS_SECRET_ACCESS_KEY=$secret
AWS_DEFAULT_REGION=auto
RESTIC_PASSWORD_FILE=$RESTIC_CONF/password
# Snapshots are filed under this name, not the hostname, so a rebuilt desktop
# continues the same history. Give a second machine its own name.
RESTIC_HOST=$name
EOF
  )
  echo "Saved $RESTIC_CONF/env and $RESTIC_CONF/password (mode 600)"
}

ensure_repo() {
  load_env
  set +e; restic cat config >/dev/null 2>&1; local rc=$?; set -e
  case $rc in
    0)  echo "Connected to existing repository."; restic snapshots --compact | tail -n 5 ;;
    10) echo "Repository doesn't exist yet, creating it..."; restic init ;;
    12) die "wrong password for this repository (edit $RESTIC_CONF/password)" ;;
    *)  restic cat config; die "couldn't reach the repository (check the R2 details in $RESTIC_CONF/env)" ;;
  esac
}

install_timers() {
  local units="$HOME/.config/systemd/user"
  mkdir -p "$units"
  cat > "$units/restic-backup.service" <<EOF
[Unit]
Description=restic backup to Cloudflare R2
Wants=network-online.target
After=network-online.target

[Service]
Type=oneshot
ExecStart=$BACKUP_DIR/bin/backup.sh
Nice=10
IOSchedulingClass=idle
EOF
  cat > "$units/restic-backup.timer" <<EOF
[Unit]
Description=Daily restic backup

[Timer]
OnCalendar=daily
RandomizedDelaySec=30min
Persistent=true

[Install]
WantedBy=timers.target
EOF
  cat > "$units/restic-prune.service" <<EOF
[Unit]
Description=restic forget/prune/check
Wants=network-online.target
After=network-online.target

[Service]
Type=oneshot
ExecStart=$BACKUP_DIR/bin/prune.sh
Nice=10
IOSchedulingClass=idle
EOF
  cat > "$units/restic-prune.timer" <<EOF
[Unit]
Description=Weekly restic prune

[Timer]
OnCalendar=Sun 12:00
RandomizedDelaySec=1h
Persistent=true

[Install]
WantedBy=timers.target
EOF
  systemctl --user daemon-reload
  systemctl --user enable --now restic-backup.timer restic-prune.timer
  systemctl --user list-timers 'restic-*'
}

install_restic
write_config
ensure_repo
if [[ "${1:-}" == "--timers" ]]; then
  install_timers
else
  echo
  echo "Timers not installed. Run 'bin/setup.sh --timers' to turn on automatic backups."
fi
