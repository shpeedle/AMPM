#!/usr/bin/env bash
# Tests install.sh from locally built release files: install, upgrade, a tampered
# archive is refused, uninstall keeps your settings.
#
#   test/install.sh     touches nothing outside a temp dir
set -uo pipefail
repo_dir="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

export HOME="$work/home"; mkdir -p "$HOME"
export PATH="$HOME/.local/bin:$PATH"
version="$(tr -d '[:space:]' < "$repo_dir/VERSION")"

"$repo_dir/scripts/build-release.sh" "$work/rel" >/dev/null || fail "building the release failed"
files="$(tar -tzf "$work/rel/ampm-$version.tar.gz")"
grep -qx "ampm-$version/bin/ampm" <<<"$files" || fail "the archive should contain bin/ampm"
grep -q "/test/" <<<"$files" && fail "the archive shouldn't contain the tests"

bash "$work/rel/install.sh" --from "$work/rel" >/dev/null || fail "install failed"
[[ -L "$HOME/.local/bin/ampm" ]] || fail "install should link ~/.local/bin/ampm"
[[ "$(ampm --version)" == "ampm $version" ]] || fail "ampm --version: $(ampm --version 2>&1)"
ampm commands --json | python3 -c 'import json,sys; assert json.load(sys.stdin)["ok"]' || fail "ampm commands should work after install"

# Upgrading over an existing install works.
mkdir -p "$HOME/.config/ampm"; echo 'KEEP_DAILY=3' > "$HOME/.config/ampm/config"
bash "$work/rel/install.sh" --from "$work/rel" >/dev/null || fail "reinstall failed"

# A tampered archive is refused, and the installed copy is left alone.
cp -r "$work/rel" "$work/bad"
printf 'x' >> "$work/bad/ampm-$version.tar.gz"
out="$(bash "$work/rel/install.sh" --from "$work/bad" 2>&1)" && fail "a tampered archive should be refused"
grep -q "doesn't match its published checksum" <<<"$out" || fail "tampering should be reported: $out"
[[ "$(ampm --version)" == "ampm $version" ]] || fail "a refused install shouldn't break the installed one"

# Uninstall removes AMPM but keeps your settings.
bash "$work/rel/install.sh" --uninstall >/dev/null || fail "uninstall failed"
[[ ! -e "$HOME/.local/bin/ampm" && ! -e "$HOME/.local/share/ampm" ]] || fail "uninstall should remove AMPM"
grep -q KEEP_DAILY=3 "$HOME/.config/ampm/config" || fail "uninstall must keep ~/.config/ampm"

echo "install test passed"
