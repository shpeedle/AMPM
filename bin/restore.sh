#!/usr/bin/env bash
# Restore a backed-up home folder into this machine's $HOME.
#
#   bin/restore.sh                    restore the latest snapshot for RESTIC_HOST (from setup)
#   bin/restore.sh 1a2b3c4d           restore a specific snapshot (IDs: bin/rs snapshots)
#   bin/restore.sh latest --dry-run -v  show what would be restored without writing anything
#
# Works when the username differs from the old machine: the old home folder is mapped to $HOME.
# Files that already exist in $HOME are overwritten by the backed-up copy.
# AMPM_YES=1 skips the confirmation (bin/ampm asks it itself).
set -euo pipefail
source "$(dirname "$0")/lib.sh"
help_if_asked "$@"
load_env

snap="${1:-latest}"; shift || true
# RESTIC_HOST only picks which "latest" to use; restic refuses it alongside an explicit ID.
[[ "$snap" == latest ]] || unset RESTIC_HOST

json="$(restic snapshots --json "$snap")"
IFS=$'\t' read -r id time oldhome < <(python3 -c '
import json, os, sys
s = json.load(sys.stdin)
if not s: sys.exit("no matching snapshot (check RESTIC_HOST in ~/.config/restic/env, or pass an ID)")
s = s[-1]
print(s["short_id"], s["time"][:16].replace("T", " "), os.path.commonpath([os.path.dirname(p) for p in s["paths"]]), sep="\t")
' <<<"$json")

echo "Snapshot $id from $time"
echo "  $oldhome  ->  $HOME"
if [[ " $* " != *" --dry-run "* && " $* " != *" -n "* && "${AMPM_YES:-}" != 1 ]]; then
  read -rp "Restore now, overwriting existing files? [y/N] " ok
  [[ "$ok" == [yY]* ]] || exit 1
fi

unset RESTIC_HOST
restic restore "$id:$oldhome" --target "$HOME" "$@"

if [[ " $* " != *" --dry-run "* && " $* " != *" -n "* ]]; then
  echo
  echo "Done. Next steps:"
  echo "  - Log out and back in so shell and desktop settings take effect"
  echo "  - Back up from this machine later with: $BACKUP_DIR/bin/backup.sh"
  echo "  - Turn on scheduled backups if you want them: $BACKUP_DIR/bin/setup.sh --timers"
  echo "  - Reinstall dependencies inside projects as needed (npm install, uv sync, cargo build...)"
fi
