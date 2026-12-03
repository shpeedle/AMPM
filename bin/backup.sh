#!/usr/bin/env bash
# Back up the paths in restic/includes.txt.
#
#   bin/backup.sh               new snapshot, keep all older ones
#   bin/backup.sh --keep 2      new snapshot, then delete all but the newest 2 and free the space
#   bin/backup.sh --dry-run -v  any other args go to restic
set -uo pipefail
source "$(dirname "$0")/lib.sh"
load_env

keep=""
args=()
while (($#)); do
  case "$1" in
    --keep) [[ "${2:-}" =~ ^[1-9][0-9]*$ ]] || die "--keep needs a number >= 1"; keep="$2"; shift 2 ;;
    *) args+=("$1"); shift ;;
  esac
done

list="$(mktemp)"; trap 'rm -f "$list"' EXIT
shopt -s nullglob
IFS=$'\n'
while read -r line; do
  [[ -z "$line" || "$line" == \#* ]] && continue
  for p in $HOME/$line; do [[ -e "$p" ]] && echo "$p"; done
done < "$BACKUP_DIR/restic/includes.txt" > "$list"
unset IFS

restic backup \
  --files-from-verbatim "$list" \
  --exclude-file "$BACKUP_DIR/restic/excludes.txt" \
  --exclude-caches \
  --tag home \
  --skip-if-unchanged \
  "${args[@]}"
rc=$?

case $rc in
  0) ;;
  3) echo "warning: some files could not be read; snapshot was still created" >&2; rc=0 ;;
  *) notify "Backup FAILED (restic exit $rc)"; exit $rc ;;
esac

# Only delete old snapshots after a successful backup, and never on a dry run.
if [[ -n "$keep" && " ${args[*]} " != *" --dry-run "* ]]; then
  echo
  echo "Keeping the newest $keep snapshot(s) for '$RESTIC_HOST', deleting older ones..."
  restic forget --host "$RESTIC_HOST" --tag home --group-by host,tags --keep-last "$keep" --prune || exit 1
fi
