#!/usr/bin/env bash
# Run AMPM's tests in a throwaway container (podman or docker), so they never touch
# your own config, keyring or storage. The repo is mounted read-only.
#
#   test/container.sh           lint, smoke test and dashboard test
#   test/container.sh bash      a shell in the test machine, to try things by hand
set -euo pipefail
repo_dir="$(cd "$(dirname "$0")/.." && pwd)"
engine="$(command -v podman || command -v docker)" || { echo "needs podman or docker" >&2; exit 1; }
image=ampm-test
"$engine" build -q -t "$image" -f "$repo_dir/test/Containerfile" "$repo_dir/test" >/dev/null
tty=(); [[ -t 0 && -t 1 ]] && tty=(-it)
if (($#)); then
  exec "$engine" run --rm "${tty[@]}" -v "$repo_dir:/ampm:ro,Z" "$image" "$@"
fi
exec "$engine" run --rm -v "$repo_dir:/ampm:ro,Z" "$image" bash -c '
  set -e
  shellcheck bin/*.sh bin/rs bin/ampm test/*.sh install.sh scripts/*.sh && PYTHONPYCACHEPREFIX=/tmp python3 -m py_compile bin/secret bin/ampm-cli && echo "lint passed"
  test/smoke.sh
  test/tui.sh
  test/cli.sh
  test/install.sh'
