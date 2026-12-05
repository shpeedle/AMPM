#!/usr/bin/env bash
# Set up AMPM on this machine.
#
#   bin/setup.sh                  install restic, add your first storage, create the repo if it's new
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

write_config() {
  load_settings
  if [[ -n "$(storage_names)" ]]; then
    echo "Using your storages:"; "$BACKUP_DIR/bin/storage.sh" | sed 's/^/  /'
    return
  fi
  if has_legacy; then
    echo "Using existing credentials in $RESTIC_CONF/env."
    echo "Tip: 'bin/storage.sh migrate' (or bin/ampm > Storage) moves them into your system keyring."
    return
  fi
  echo
  "$BACKUP_DIR/bin/storage.sh" add
}

ensure_repo() {
  load_env
  if [[ -n "$AMPM_STORAGE_NAME" ]]; then
    set +e; "$BACKUP_DIR/bin/storage.sh" check "$AMPM_STORAGE_NAME"; local rc=$?; set -e
    case $rc in
      0)  restic snapshots --compact | tail -n 5 ;;
      10) echo "Creating it..."; restic init ;;
      *)  die "fix the storage details with bin/ampm > Storage, or bin/storage.sh remove $AMPM_STORAGE_NAME and add it again" ;;
    esac
    return
  fi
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

# The command the timers run. A path inside the Nix store disappears after an upgrade and
# garbage collection, so there it must be an ampm on PATH (~/.nix-profile/bin/ampm,
# /etc/profiles/per-user/$USER/bin/ampm, ...), not this copy.
timer_command() {
  local a; a="$(command -v ampm 2>/dev/null || true)"
  if [[ "$BACKUP_DIR" == /nix/store/* ]]; then
    [[ -n "$a" && "$a" != /nix/store/* ]] \
      || die "scheduled backups need AMPM installed (nix profile install, home-manager or NixOS), not just run from the Nix store"
    echo "$a"
  else
    echo "$BACKUP_DIR/bin/ampm"
  fi
}

install_timers() {
  command -v systemctl >/dev/null || die "scheduled backups need systemd; run 'ampm backup' from cron instead"
  local cmd; cmd="$(timer_command)"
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
ExecStart=$cmd backup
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
ExecStart=$cmd prune --yes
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
ensure_settings_files
ensure_repo
if [[ "${1:-}" == "--timers" ]]; then
  install_timers
else
  echo
  echo "Timers not installed. Run 'bin/setup.sh --timers' to turn on scheduled backups."
fi
