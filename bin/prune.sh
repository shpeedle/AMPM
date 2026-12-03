#!/usr/bin/env bash
# Drop old snapshots, free the space, and spot-check the repository.
set -uo pipefail
source "$(dirname "$0")/lib.sh"
load_env

restic forget --group-by host,tags \
  --keep-daily 7 --keep-weekly 4 --keep-monthly 12 \
  --prune \
  && restic check --read-data-subset=2% \
  || { notify "Prune/check FAILED. Run: journalctl --user -u restic-prune"; exit 1; }
