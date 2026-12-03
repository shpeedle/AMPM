# Shared helpers, sourced by the other scripts.
BACKUP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RESTIC_CONF="${RESTIC_CONF:-$HOME/.config/restic}"
export PATH="$HOME/.local/bin:$PATH"

die() { echo "error: $*" >&2; exit 1; }

load_env() {
  [[ -f "$RESTIC_CONF/env" ]] || die "no $RESTIC_CONF/env, run bin/setup.sh first"
  set -a; source "$RESTIC_CONF/env"; set +a
}

notify() {
  echo "$*" >&2
  command -v notify-send >/dev/null && notify-send -u critical "restic backup" "$*" || true
}
