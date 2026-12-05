#!/usr/bin/env bash
# Delete snapshots and free their space.
#
#   bin/forget.sh                 list snapshots
#   bin/forget.sh 1a2b3c4d ...    delete these snapshots (asks first)
#
# Data still used by a remaining snapshot is kept; only what nothing else needs is removed.
# AMPM_YES=1 skips the confirmation (bin/ampm asks it itself).
set -euo pipefail
source "$(dirname "$0")/lib.sh"
help_if_asked "$@"
load_env
# Show and accept snapshots from every backup name; restic refuses explicit IDs with a host filter.
unset RESTIC_HOST

if (($# == 0)); then
  restic snapshots --compact
  if [[ "${AMPM_YES:-}" != 1 ]]; then
    echo
    echo "Delete with: bin/forget.sh <ID> [<ID> ...]"
  fi
  exit 0
fi

restic snapshots --compact "$@"
if [[ "${AMPM_YES:-}" != 1 ]]; then
  read -rp "Delete these snapshot(s) permanently? [y/N] " ok
  [[ "$ok" == [yY]* ]] || exit 1
fi
restic forget "$@" --prune
