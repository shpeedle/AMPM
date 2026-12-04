#!/usr/bin/env bash
# Set up AMPM on this machine.
#
#   bin/setup.sh                  install restic, save storage details, create the repo if it's new
#   bin/setup.sh --timers         also install (or update) the scheduled backup and prune timers
#   bin/setup.sh --remove-timers  turn the scheduled backup and prune off again
#
# On a fresh machine, run it WITHOUT --timers, run bin/restore.sh, then run it with --timers.
# If a timer fired first, it would take a snapshot of the empty home folder.
set -euo pipefail
source "$(dirname "$0")/lib.sh"
help_if_asked "$@"

MIN_RESTIC=0.17.0   # needed for backup --skip-if-unchanged

version_ge() { [[ "$(printf '%s\n%s\n' "$2" "$1" | sort -V | head -n1)" == "$2" ]]; }

install_restic() {
  local have=""
  if command -v restic >/dev/null; then
    have="$(restic version | awk '{print $2}')"
    if version_ge "$have" "$MIN_RESTIC"; then
      echo "restic already installed: $(restic version)"
      return
    fi
    echo "restic $have is older than $MIN_RESTIC; installing a newer one to ~/.local/bin ..."
  else
    echo "Installing restic to ~/.local/bin ..."
  fi

  local arch
  case "$(uname -m)" in
    x86_64|amd64)  arch=amd64 ;;
    aarch64|arm64) arch=arm64 ;;
    armv6l|armv7l) arch=arm ;;
    i?86)          arch=386 ;;
    *) die "no restic download for $(uname -m); install restic $MIN_RESTIC+ yourself and re-run" ;;
  esac
  [[ "$(uname -s)" == Linux ]] || die "automatic install is Linux-only; install restic $MIN_RESTIC+ yourself and re-run"

  local get tmp v base file
  if command -v curl >/dev/null; then get="curl -fsSL -o"; else get="wget -qO"; fi
  tmp="$(mktemp -d)"
  $get "$tmp/latest.json" https://api.github.com/repos/restic/restic/releases/latest
  v="$(grep -m1 '"tag_name"' "$tmp/latest.json" | sed -E 's/.*"v([^"]+)".*/\1/')"
  [[ -n "$v" ]] || die "couldn't find the latest restic release (GitHub API rate limit?)"
  base="https://github.com/restic/restic/releases/download/v$v"
  file="restic_${v}_linux_${arch}"
  $get "$tmp/$file.bz2" "$base/$file.bz2"
  $get "$tmp/SHA256SUMS" "$base/SHA256SUMS"
  (cd "$tmp" && grep " $file.bz2\$" SHA256SUMS | sha256sum -c -)
  bunzip2 "$tmp/$file.bz2"
  mkdir -p "$HOME/.local/bin"
  install -m 755 "$tmp/$file" "$HOME/.local/bin/restic"
  rm -rf "$tmp"
  hash -r
  restic version
}

# Write KEY=value lines that are safe to source, whatever the value contains.
env_line() { printf '%s=%q\n' "$1" "$2"; }

write_config() {
  if [[ -f "$RESTIC_CONF/env" ]]; then
    echo "Using existing credentials in $RESTIC_CONF (delete that folder to start over)"
    return
  fi
  local choice repo="" key="" secret="" region="auto" name pw pw2
  echo
  echo "Where should backups be stored?"
  echo "  1) Cloudflare R2  (10 GB free, no egress fees)"
  echo "  2) Another S3-compatible service  (Backblaze B2, AWS S3, Wasabi, MinIO, ...)"
  echo "  3) Any other restic repository  (USB disk, NAS, sftp:, rest:, ...)"
  read -rp "Choice [1]: " choice
  case "${choice:-1}" in
    1)
      local account bucket
      echo
      echo "Cloudflare R2 details (Dashboard > R2 > your bucket / Manage API tokens):"
      read -rp "  Account ID: " account
      read -rp "  Bucket name: " bucket
      repo="s3:https://$account.r2.cloudflarestorage.com/$bucket"
      ;;
    2)
      local endpoint bucket
      echo
      read -rp "  S3 endpoint URL (e.g. https://s3.us-west-004.backblazeb2.com): " endpoint
      [[ "$endpoint" == *://* ]] || endpoint="https://$endpoint"
      read -rp "  Bucket name: " bucket
      read -rp "  Region [auto]: " region; region="${region:-auto}"
      repo="s3:${endpoint%/}/$bucket"
      ;;
    3)
      echo
      echo "  Any restic repository string, see https://restic.readthedocs.io/en/stable/030_preparing_a_new_repo.html"
      read -rp "  Repository (e.g. /media/usb/ampm or sftp:me@nas:/srv/ampm): " repo
      ;;
    *) die "pick 1, 2 or 3" ;;
  esac
  [[ -n "$repo" ]] || die "no repository given"
  if [[ "$repo" == s3:* ]]; then
    read -rp "  Access Key ID: " key
    read -rsp "  Secret Access Key: " secret; echo
  fi
  echo
  echo "Backup name: snapshots are filed under it. Reuse the same name when rebuilding a"
  echo "machine; give a second machine that backs up at the same time its own (e.g. laptop)."
  read -rp "  Backup name [main]: " name; name="${name:-main}"
  echo
  echo "Repository password. Use the same one on every machine."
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
   {
     echo "# AMPM credentials. Not backed up: keep these values in your password manager."
     env_line RESTIC_REPOSITORY "$repo"
     if [[ "$repo" == s3:* ]]; then
       env_line AWS_ACCESS_KEY_ID "$key"
       env_line AWS_SECRET_ACCESS_KEY "$secret"
       env_line AWS_DEFAULT_REGION "$region"
     fi
     env_line RESTIC_PASSWORD_FILE "$RESTIC_CONF/password"
     echo "# Snapshots are filed under this name, not the hostname, so a rebuilt machine"
     echo "# continues the same history. Give a second machine its own name."
     env_line RESTIC_HOST "$name"
   } > "$RESTIC_CONF/env"
  )
  echo "Saved $RESTIC_CONF/env and $RESTIC_CONF/password (mode 600)"
}

# Give people a place to tailor AMPM without editing the repo.
write_settings() {
  mkdir -p "$AMPM_CONF"
  if [[ ! -f "$AMPM_CONF/config" ]]; then
    cp "$BACKUP_DIR/config.example" "$AMPM_CONF/config"
    echo "Created $AMPM_CONF/config (retention, schedules and more; all optional)"
  fi
  if [[ ! -f "$AMPM_CONF/includes.txt" ]]; then
    cat > "$AMPM_CONF/includes.txt" <<'EOF'
# Extra paths to back up, added to AMPM's defaults (restic/includes.txt in the repo).
# One per line, relative to $HOME. Globs are allowed; missing paths are skipped.
# Examples:
#   Games/saves
#   .local/share/my-app
EOF
    echo "Created $AMPM_CONF/includes.txt (extra paths to back up)"
  fi
  if [[ ! -f "$AMPM_CONF/excludes.txt" ]]; then
    cat > "$AMPM_CONF/excludes.txt" <<'EOF'
# Extra restic exclude patterns, added to AMPM's defaults (restic/excludes.txt in the repo).
# $HOME is expanded. A name with no slash matches anywhere. This is also how you
# drop a default include you don't want. Examples:
#   $HOME/Videos
#   $HOME/Downloads
#   *.mkv
EOF
    echo "Created $AMPM_CONF/excludes.txt (extra things to skip)"
  fi
}

ensure_repo() {
  load_env
  set +e; restic cat config >/dev/null 2>&1; local rc=$?; set -e
  case $rc in
    0)  echo "Connected to existing repository."; restic snapshots --compact | tail -n 5 ;;
    10) echo "Repository doesn't exist yet, creating it..."; restic init ;;
    12) die "wrong password for this repository (edit $RESTIC_CONF/password)" ;;
    *)  restic cat config || true; die "couldn't reach the repository (check $RESTIC_CONF/env)" ;;
  esac
}

check_schedule() {
  if command -v systemd-analyze >/dev/null && ! systemd-analyze calendar "$1" >/dev/null 2>&1; then
    die "$2='$1' is not a valid systemd calendar expression (see 'man systemd.time')"
  fi
}

install_timers() {
  command -v systemctl >/dev/null || die "scheduled backups need systemd; run bin/backup.sh from cron instead"
  load_env
  check_schedule "$BACKUP_SCHEDULE" BACKUP_SCHEDULE
  check_schedule "$PRUNE_SCHEDULE" PRUNE_SCHEDULE
  local units="$HOME/.config/systemd/user"
  mkdir -p "$units"
  cat > "$units/restic-backup.service" <<EOF
[Unit]
Description=AMPM backup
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
Description=Scheduled AMPM backup

[Timer]
OnCalendar=$BACKUP_SCHEDULE
RandomizedDelaySec=30min
Persistent=true

[Install]
WantedBy=timers.target
EOF
  cat > "$units/restic-prune.service" <<EOF
[Unit]
Description=AMPM forget/prune/check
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
Description=Scheduled AMPM prune

[Timer]
OnCalendar=$PRUNE_SCHEDULE
RandomizedDelaySec=1h
Persistent=true

[Install]
WantedBy=timers.target
EOF
  systemctl --user daemon-reload
  systemctl --user enable --now restic-backup.timer restic-prune.timer
  systemctl --user list-timers 'restic-*'
}

remove_timers() {
  systemctl --user disable --now restic-backup.timer restic-prune.timer 2>/dev/null || true
  rm -f "$HOME/.config/systemd/user"/restic-{backup,prune}.{service,timer}
  systemctl --user daemon-reload
  echo "Scheduled backups are off."
}

case "${1:-}" in
  --remove-timers) remove_timers; exit 0 ;;
  ""|--timers) ;;
  *) die "unknown option '$1' (see bin/setup.sh --help)" ;;
esac

install_restic
write_config
write_settings
ensure_repo
if [[ "${1:-}" == "--timers" ]]; then
  install_timers
else
  echo
  echo "Timers not installed. Run 'bin/setup.sh --timers' to turn on scheduled backups."
fi
