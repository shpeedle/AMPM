#!/usr/bin/env bash
# Back up the paths in restic/includes.txt. Extra args go to restic (e.g. --dry-run -v).
set -uo pipefail
source "$(dirname "$0")/lib.sh"
load_env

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
  "$@"
rc=$?

case $rc in
  0) ;;
  3) echo "warning: some files could not be read; snapshot was still created" >&2; rc=0 ;;
  *) notify "Backup FAILED (restic exit $rc). Run: journalctl --user -u restic-backup" ;;
esac
exit $rc
