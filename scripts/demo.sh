#!/usr/bin/env bash
# Record docs/demo.gif with vhs in a podman (or docker) container, using a made-up home
# folder and a local repository: nothing from your machine appears in it.
#
#   scripts/demo.sh
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
engine="$(command -v podman || command -v docker)" || { echo "needs podman or docker" >&2; exit 1; }
"$engine" build -q -t ampm-demo -f "$repo/docs/demo/Containerfile" "$repo/docs/demo" >/dev/null
"$engine" run --rm -v "$repo:/ampm:ro,Z" -v "$repo/docs:/out:Z" --entrypoint bash ampm-demo \
  -c '/ampm/docs/demo/prepare.sh && vhs /ampm/docs/demo/demo.tape'
echo "Wrote docs/demo.gif"
