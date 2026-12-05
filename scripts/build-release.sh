#!/usr/bin/env bash
# Build the release files for the version in VERSION into a folder:
#   ampm-VERSION.tar.gz   the scripts, default lists and docs (no tests or CI files)
#   install.sh            the installer
#   SHA256SUMS            checksums of both
#
#   scripts/build-release.sh [OUTDIR]     default: dist/
# From a git checkout it packs the committed files (git archive, honouring
# .gitattributes export-ignore); otherwise it packs the working folder.
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
out="${1:-$repo/dist}"
version="$(tr -d '[:space:]' < "$repo/VERSION")"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+ ]] || { echo "error: VERSION isn't a version number" >&2; exit 1; }
mkdir -p "$out"
archive="ampm-$version.tar.gz"
if git -C "$repo" rev-parse --git-dir >/dev/null 2>&1; then
  git -C "$repo" archive --format=tar.gz --prefix="ampm-$version/" -o "$out/$archive" HEAD
else
  tar -czf "$out/$archive" -C "$repo" --transform "s#^\\.#ampm-$version#" \
    --exclude=./.git --exclude=./.gitattributes --exclude=./.github --exclude=./test --exclude=./scripts --exclude=./dist \
    --exclude='__pycache__' .
fi
cp "$repo/install.sh" "$out/install.sh"
(cd "$out" && sha256sum "$archive" install.sh > SHA256SUMS)
echo "Built $out/$archive"
