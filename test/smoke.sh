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

# --- Storages (secrets in a private file, never the real keyring) ------------------
export HOME="$old" AMPM_SECRET_BACKEND=file
count() { "$repo_dir/bin/rs" snapshots --json | python3 -c 'import json,sys; print(len(json.load(sys.stdin)))'; }

# Adding a storage doesn't change where backups go by default. --to picks storages for
# one backup; a storage whose repository doesn't exist yet fails with a clear message
# without stopping the others.
printf '3\n%s\nextra\n\n\nx-password\nx-password\n' "$work/repo3" | "$repo_dir/bin/storage.sh" add >/dev/null
grep -q '^ST_BACKUP_HERE=no' "$old/.config/ampm/storage/extra.conf" || fail "a new storage shouldn't join the defaults"
before="$(AMPM_STORAGE=-legacy count)"
"$repo_dir/bin/backup.sh" --quiet >/dev/null || fail "default backup should go to old-style only"
[[ "$(AMPM_STORAGE=-legacy count)" == $((before + 1)) ]] || fail "default backup should reach old-style"
before="$(AMPM_STORAGE=-legacy count)"
out="$("$repo_dir/bin/backup.sh" --quiet --to old-style,extra 2>&1)" && fail "backup should report the missing repository"
grep -q "no repository in 'extra'" <<<"$out" || fail "missing-repository error should name the storage: $out"
[[ "$(AMPM_STORAGE=-legacy count)" == $((before + 1)) ]] || fail "old-style credentials should still be backed up"
"$repo_dir/bin/storage.sh" here old-style off >/dev/null
"$repo_dir/bin/backup.sh" --quiet 2>/dev/null && fail "with nothing set to back up here, backup should refuse"
"$repo_dir/bin/storage.sh" here old-style on >/dev/null
"$repo_dir/bin/storage.sh" remove extra >/dev/null

# Old-style credentials move into a storage; the plain-text files go away.
"$repo_dir/bin/storage.sh" migrate >/dev/null
[[ -f "$old/.config/ampm/storage/local.conf" && ! -e "$conf/env" && ! -e "$conf/password" ]] \
  || fail "migrate should create storage 'local' and remove the old files"
! grep -q test-password "$old/.config/ampm/storage/local.conf" || fail "password leaked into the storage file"
[[ "$(count)" == 3 ]] || fail "migrated storage should still see its snapshots"

# A second storage; backups go to both.
printf '3\n%s\nusb\n\n\nother-password\nother-password\n' "$work/repo2" \
  | "$repo_dir/bin/storage.sh" add >/dev/null
"$repo_dir/bin/storage.sh" here usb on >/dev/null
"$repo_dir/bin/storage.sh" init usb >/dev/null
"$repo_dir/bin/backup.sh" --quiet >/dev/null
[[ "$(AMPM_STORAGE=local count)" == 4 && "$(AMPM_STORAGE=usb count)" == 1 ]] \
  || fail "a backup should go to every storage marked 'back up here'"
"$repo_dir/bin/storage.sh" use usb >/dev/null
[[ "$(count)" == 1 ]] || fail "'storage.sh use' should switch the current storage"
"$repo_dir/bin/storage.sh" check usb >/dev/null || fail "check should connect to usb"

# A new backup name starts a new backup set.
sed -i 's/^ST_BACKUP_NAME=.*/ST_BACKUP_NAME=laptop/' "$old/.config/ampm/storage/usb.conf"
AMPM_STORAGE=usb "$repo_dir/bin/backup.sh" --quiet >/dev/null
[[ "$("$repo_dir/bin/rs" snapshots --json --host laptop | python3 -c 'import json,sys; print(len(json.load(sys.stdin)))')" == 1 ]] \
  || fail "a new backup name should start a new set"

"$repo_dir/bin/storage.sh" remove usb >/dev/null
[[ ! -e "$old/.config/ampm/storage/usb.conf" && ! -e "$conf/storage/usb.secrets" ]] || fail "remove should forget usb"

echo "smoke test passed"
