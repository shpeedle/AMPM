# Shared helpers, sourced by the other scripts.
# shellcheck shell=bash
BACKUP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# Credentials (repository, keys, password). Never backed up.
RESTIC_CONF="${RESTIC_CONF:-$HOME/.config/restic}"
# Your settings and extra include/exclude lists. Backed up with ~/.config.
AMPM_CONF="${AMPM_CONF:-$HOME/.config/ampm}"
export PATH="$HOME/.local/bin:$PATH"

die() { echo "error: $*" >&2; exit 1; }

# Print the comment block at the top of the calling script when -h/--help is passed.
help_if_asked() {
  local a
  for a in "$@"; do
    if [[ "$a" == -h || "$a" == --help ]]; then
      sed -n '2,/^[^#]/{/^#/!q;s/^# \{0,1\}//;p}' "$0"
      exit 0
    fi
  done
}

# Settings with their defaults. Override any of them in $AMPM_CONF/config
# (see config.example in the repo).
# shellcheck disable=SC2034  # used by the scripts that source this file
load_settings() {
  KEEP_LAST=0
  KEEP_DAILY=7
  KEEP_WEEKLY=4
  KEEP_MONTHLY=12
  KEEP_YEARLY=0
  CHECK_SUBSET=2%
  BACKUP_SCHEDULE=daily
  PRUNE_SCHEDULE="Sun 12:00"
  USE_DEFAULT_LISTS=yes
  NOTIFY=yes
  if [[ -f "$AMPM_CONF/config" ]]; then
    # shellcheck source=/dev/null
    source "$AMPM_CONF/config"
  fi
}

load_env() {
  [[ -f "$RESTIC_CONF/env" ]] || die "no $RESTIC_CONF/env, run bin/setup.sh first"
  set -a
  # shellcheck source=/dev/null
  source "$RESTIC_CONF/env"
  set +a
  load_settings
}

# The include/exclude files in use: the repo defaults (unless USE_DEFAULT_LISTS=no),
# then your own from $AMPM_CONF, if present.
list_files() {
  local name="$1"
  [[ "$USE_DEFAULT_LISTS" == no ]] || echo "$BACKUP_DIR/restic/$name"
  [[ ! -f "$AMPM_CONF/$name" ]] || echo "$AMPM_CONF/$name"
}

# Give people a place to tailor AMPM without editing the repo.
ensure_settings_files() {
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

notify() {
  echo "$*" >&2
  if [[ "$NOTIFY" != no ]] && command -v notify-send >/dev/null; then
    notify-send -u critical "AMPM backup" "$*" || true
  fi
}
