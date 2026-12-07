#!/usr/bin/env bash
# Drop old snapshots, free the space, and spot-check the repository, in every storage
# marked "back up here" (or only AMPM_STORAGE=NAME).
#
#   bin/prune.sh            apply the retention policy, then verify CHECK_SUBSET of the data
#   bin/prune.sh --dry-run  show what would be deleted, change nothing
#
# The policy comes from KEEP_LAST / KEEP_DAILY / KEEP_WEEKLY / KEEP_MONTHLY / KEEP_YEARLY
# in ~/.config/ampm/config (defaults: 7 daily, 4 weekly, 12 monthly). 0 turns a rule off.
set -uo pipefail
source "$(dirname "$0")/lib.sh"
help_if_asked "$@"
load_settings
for_each_target "$@"       # several storages marked "back up here": once for each
AMPM_NOTIFY_FAILURE="Clean-up FAILED" load_env
[[ -n "$AMPM_STORAGE_NAME" || -n "${AMPM_STORAGE:-}" ]] && echo "→ Cleaning up $(loaded_label)"

policy=()
for rule in last daily weekly monthly yearly; do
  var="KEEP_${rule^^}"
  n="${!var}"
  [[ "$n" =~ ^[0-9]+$ ]] || die "$var must be a number, got '$n'"
  ((n > 0)) && policy+=("--keep-$rule" "$n")
done
((${#policy[@]})) || die "every KEEP_* setting is 0; that would delete all snapshots"

if [[ " $* " == *" --dry-run "* || " $* " == *" -n "* ]]; then
  exec restic forget --compact --group-by host,tags "${policy[@]}" --dry-run
fi

failed() { notify "Prune/check FAILED. Run: journalctl --user -u restic-prune"; exit 1; }

restic forget --compact --group-by host,tags "${policy[@]}" --prune || failed
if [[ "$CHECK_SUBSET" != 0 && "$CHECK_SUBSET" != 0% ]]; then
  restic check --read-data-subset="$CHECK_SUBSET" || failed
fi
