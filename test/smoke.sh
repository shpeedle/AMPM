#!/usr/bin/env bash
# End-to-end test against a throwaway local repository: back up a fake home folder,
# restore it into a second one under a different path, and compare.
#
#   test/smoke.sh     needs restic 0.17+ and python3; touches nothing outside a temp dir
set -euo pipefail
repo_dir="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

old="$work/home/alice"; new="$work/home/bob"
mkdir -p "$old/Documents/sub" "$old/.ssh" "$old/repos/app/node_modules/x" "$old/Videos" "$old/extra" "$new"
echo hello      > "$old/Documents/a.txt"
echo nested     > "$old/Documents/sub/b.txt"
echo key        > "$old/.ssh/id_test"
echo code       > "$old/repos/app/main.py"
echo dep        > "$old/repos/app/node_modules/x/index.js"
echo big        > "$old/Videos/movie.mkv"
echo mine       > "$old/extra/custom.txt"
echo 'echo hi'  > "$old/tool.sh"

# Credentials and settings, as bin/setup.sh would write them.
conf="$old/.config/restic"; mkdir -p "$conf" "$old/.config/ampm"
echo test-password > "$conf/password"
cat > "$conf/env" <<ENV
RESTIC_REPOSITORY=$work/repo
RESTIC_PASSWORD_FILE=$conf/password
RESTIC_HOST=main
ENV
echo extra             > "$old/.config/ampm/includes.txt"
# shellcheck disable=SC2016  # restic expands $HOME itself
echo '$HOME/Videos'    > "$old/.config/ampm/excludes.txt"
echo 'KEEP_LAST=1'     > "$old/.config/ampm/config"

export HOME="$old"
"$repo_dir/bin/rs" init >/dev/null
"$repo_dir/bin/backup.sh" --quiet
"$repo_dir/bin/backup.sh" --quiet --keep 1 >/dev/null
"$repo_dir/bin/prune.sh" --dry-run >/dev/null
[[ "$("$repo_dir/bin/rs" snapshots --json | python3 -c 'import json,sys; print(len(json.load(sys.stdin)))')" == 1 ]] \
  || fail "--keep 1 should leave one snapshot"

# Restore on the "new machine": same credentials, different home folder.
mkdir -p "$new/.config"; cp -r "$conf" "$new/.config/restic"
sed -i "s#$conf#$new/.config/restic#" "$new/.config/restic/env"
export HOME="$new"
echo y | "$repo_dir/bin/restore.sh" >/dev/null

for f in Documents/a.txt Documents/sub/b.txt .ssh/id_test repos/app/main.py extra/custom.txt tool.sh .config/ampm/config; do
  cmp -s "$old/$f" "$new/$f" || fail "$f was not restored"
done
for f in repos/app/node_modules Videos; do
  [[ ! -e "$new/$f" ]] || fail "$f should have been excluded"
done
"$repo_dir/bin/rs" ls latest | grep -q '\.config/restic' && fail ".config/restic should not be backed up"

echo "smoke test passed"
