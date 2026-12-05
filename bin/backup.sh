#!/usr/bin/env bash
# Back up the paths in the include lists (restic/includes.txt and ~/.config/ampm/includes.txt).
#
#   bin/backup.sh               new snapshot, keep all older ones
#   bin/backup.sh --keep 2      new snapshot, then delete all but the newest 2 and free the space
#   bin/backup.sh --dry-run -v  any other args go to restic
set -uo pipefail
source "$(dirname "$0")/lib.sh"
help_if_asked "$@"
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
excludes=()
while read -r f; do excludes+=(--exclude-file "$f"); done < <(list_files excludes.txt)

shopt -s nullglob
IFS=$'\n'
while read -r inc; do
  while read -r line; do
    line="${line%$'\r'}"
    [[ -z "$line" || "$line" == \#* ]] && continue
    # Unquoted on purpose: globs in the list are expanded, relative to $HOME.
    # shellcheck disable=SC2086
    for p in $HOME/$line; do [[ -e "$p" ]] && echo "$p"; done
  done < "$inc"
done < <(list_files includes.txt) | sort -u > "$list"
unset IFS

[[ -s "$list" ]] || die "nothing to back up: none of the paths in the include lists exist"

restic backup \
  --files-from-verbatim "$list" \
  "${excludes[@]}" \
  --exclude-caches \
  --tag home \
  --skip-if-unchanged \
  "${args[@]}"
rc=$?

case $rc in
  0) ;;
  3) echo "warning: some files could not be read; snapshot was still created" >&2; rc=0 ;;
  130) echo "Backup cancelled; no snapshot was made" >&2; exit 130 ;;
  *) notify "Backup FAILED (restic exit $rc)"; exit $rc ;;
esac

# Only delete old snapshots after a successful backup, and never on a dry run.
if [[ -n "$keep" && " ${args[*]} " != *" --dry-run "* && " ${args[*]} " != *" -n "* ]]; then
  echo
  echo "Keeping the newest $keep snapshot(s) for '$RESTIC_HOST', deleting older ones..."
  restic forget --host "$RESTIC_HOST" --tag home --group-by host,tags --keep-last "$keep" --prune || exit 1
fi
