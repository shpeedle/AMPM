#!/usr/bin/env bash
# Tests the command line (bin/ampm COMMAND) the way a script or AI agent uses it:
# JSON output, exit codes, and --yes before anything is deleted or overwritten.
#
#   test/cli.sh     needs restic 0.17+ and python3; touches nothing outside a temp dir
set -uo pipefail
repo_dir="$(cd "$(dirname "$0")/.." && pwd)"
AMPM="${AMPM:-$repo_dir/bin/ampm}"   # or another build, like the Nix package
# The scripts behind $AMPM: next to it, or where a wrapper (like Nix's) execs them.
bin_dir="$(dirname "$(readlink -f "$AMPM")")"
[[ -f "$bin_dir/lib.sh" ]] || bin_dir="$(dirname "$(sed -n 's/^exec "\([^"]*\)".*/\1/p' "$AMPM")")"
[[ -f "$bin_dir/lib.sh" ]] || { echo "can't find lib.sh for $AMPM" >&2; exit 1; }
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
fail() { echo "FAIL: $*" >&2; [[ -n "${out:-}" ]] && echo "--- last output ---" >&2 && echo "$out" >&2; exit 1; }

export HOME="$work/home" AMPM_SECRET_BACKEND=file
unset AMPM_STORAGE AMPM_JSON
mkdir -p "$HOME/Documents" "$HOME/.ssh"
echo hello > "$HOME/Documents/a.txt"
echo key   > "$HOME/.ssh/id_test"

# ampm ARGS...: run with --json; sets $out (stdout) and $rc.
ampm() { out="$("$AMPM" "$@" --json 2>"$work/stderr")"; rc=$?; }
# field EXPR: evaluate a Python expression on the JSON output (as d).
field() { python3 -c 'import json,sys; d=json.loads(sys.stdin.read()); print(eval(sys.argv[1]))' "$1" <<<"$out"; }
expect() { # expect RC: the last command exited with RC and printed valid JSON
  [[ $rc == "$1" ]] || fail "expected exit $1, got $rc"
  field 'd["ok"]' >/dev/null || fail "output isn't JSON"
}

# Before anything is set up.
ampm status;                                        expect 0
[[ "$(field 'd["configured"]')" == False ]]         || fail "status should say not configured"
ampm snapshots;                                     expect 5
[[ "$(field 'd["error"]["code"]')" == not_configured ]] || fail "snapshots before setup should be not_configured"

# Add a storage without prompts; the password comes from stdin.
out="$(echo pw | "$AMPM" storage add usb --type local --path "$work/repo" --password-stdin --init --json)"; rc=$?
expect 0
[[ "$(field 'd["connection"]')" == initialized ]]   || fail "storage add --init should create the repository"
[[ "$(field 'd["storage"]["backup_here"]')" == True ]] || fail "the first storage should be backed up to"
grep -rq pw "$HOME/.config/ampm" && fail "the password must not be written to ~/.config/ampm"

# Backup, then look around.
ampm backup;                                        expect 0
[[ "$(field 'd["results"][0]["files_new"]')" -ge 2 ]] || fail "backup should report new files"
snap="$(field 'd["results"][0]["snapshot"]')"
ampm backup --dry-run;                              expect 0
ampm snapshots;                                     expect 0
[[ "$(field 'len(d["snapshots"])')" == 1 ]]         || fail "a dry run shouldn't make a snapshot"
ampm ls latest Documents;                           expect 0
[[ "$(field 'd["entries"][0]["path"]')" == "$HOME/Documents/a.txt" ]] || fail "ls should list Documents/a.txt"
ampm find a.txt;                                    expect 0
[[ "$(field 'd["total"]')" == 1 ]]                  || fail "find should find a.txt"
ampm status;                                        expect 0
[[ "$(field 'd["snapshots"]')" == 1 && "$(field 'd["last_backup"]["id"]')" == "$snap" ]] || fail "status should show the backup"

# The restore drill restores a sample into a temp folder and compares it with the originals.
ampm verify --files 5;                              expect 0
[[ "$(field 'd["restored_ok"]')" -ge 2 && "$(field 'd["compared_with_home"]')" -ge 1 ]] || fail "verify should restore and compare files"
[[ "$(field 'd["problems"]')" == "[]" ]]            || fail "verify should find no problems"

# Restore: the home folder needs --yes; an empty folder doesn't.
echo changed > "$HOME/Documents/a.txt"
ampm restore latest;                                expect 3
[[ "$(field 'd["error"]["code"]')" == confirmation_required ]] || fail "restore into home should need --yes"
grep -q changed "$HOME/Documents/a.txt"             || fail "restore without --yes must not write"
ampm restore latest --dry-run;                      expect 0
ampm restore latest --yes;                          expect 0
grep -q hello "$HOME/Documents/a.txt"               || fail "restore --yes should bring a.txt back"
ampm restore latest --path Documents/a.txt --target "$work/out"; expect 0
[[ -f "$work/out/Documents/a.txt" && ! -e "$work/out/.ssh" ]] || fail "restore --path should restore only that path"
ampm restore latest --path Documents/nope --target "$work/out2"; expect 4

# Deleting needs --yes.
ampm forget "$snap";                                expect 3
ampm snapshots; [[ "$(field 'len(d["snapshots"])')" == 1 ]] || fail "forget without --yes must not delete"
ampm forget deadbeef;                               expect 4
ampm prune;                                         expect 0
[[ "$(field 'd["deleted"]')" == 0 ]]                || fail "nothing should be pruned yet"
ampm prune --yes;                                   expect 0   # what scheduled clean-ups run: also checks the data
[[ "$(field 'd["deleted"]')" == 0 ]]                || fail "prune --yes with nothing old shouldn't delete"
ampm backup --keep 1;                               expect 0
ampm forget "$snap" --yes;                          expect 4   # --keep 1 already removed it

# Settings.
ampm config set keep "30 days";                     expect 0
ampm config get keep_daily;                         expect 0
[[ "$(field 'd["keep_daily"]')" == 30 ]]            || fail "keep 30 days should set keep_daily=30"
ampm config set keep "1 year";                      expect 0
ampm config set keep "forever";                     expect 2
ampm config set check_subset 500%;                  expect 2
ampm config set notify off;                         expect 0
[[ "$(field 'd["notify"]')" == no ]]                || fail "notify off should save no"
ampm include add Games/saves;                       expect 0
ampm include remove .ssh;                           expect 0
# shellcheck disable=SC2016  # a literal $HOME, as written in the file
grep -qxF '$HOME/.ssh' "$HOME/.config/ampm/excludes.txt" || fail "removing a default include should turn it off"
ampm include add .ssh;                              expect 0
# shellcheck disable=SC2016
grep -qxF '$HOME/.ssh' "$HOME/.config/ampm/excludes.txt" && fail "adding a default include back should turn it on"
ampm exclude add '*.iso';                           expect 0
ampm exclude list;                                  expect 0
[[ "$(field '"*.iso" in [i["pattern"] for i in d["yours"]]')" == True ]] || fail "exclude list should show *.iso"

# Storages and errors.
ampm --storage nope status;                         expect 4
ampm storage check usb;                             expect 0
AMPM_PASSWORD=wrong "$AMPM" storage add bad --type local --path "$work/repo" --json >/dev/null; rc=$?
[[ $rc == 12 ]]                                     || fail "a wrong password should exit 12, got $rc"
ampm storage remove bad;                            expect 3
ampm storage remove bad --yes;                      expect 0
ampm bogus;                                         expect 2
ampm commands;                                      expect 0
[[ "$(field 'len(d["commands"])')" -ge 20 ]]        || fail "commands should describe every command"

# Secrets fetched each time instead of saved: a password command, and S3 keys from a
# command or an AWS profile. The fake `aws` acts like an SSO login, valid or expired.
mkdir -p "$work/bin"
printf '#!%s\n' "$(command -v bash)" > "$work/bin/aws"   # no /usr/bin/env in the Nix sandbox
cat >> "$work/bin/aws" <<'EOF'
[[ "$*" == "configure export-credentials --format process --profile work" ]] || { echo "unexpected: $*" >&2; exit 2; }
if [[ -n "${FAKE_SSO_EXPIRED:-}" ]]; then
  echo "Error when retrieving token from sso: Token has expired and refresh failed" >&2; exit 255
fi
echo '{"Version": 1, "AccessKeyId": "ASIAFAKE", "SecretAccessKey": "fake secret", "SessionToken": "tok"}'
EOF
chmod +x "$work/bin/aws"
export PATH="$work/bin:$PATH"
printf 'pw\n' > "$work/vault"
ampm storage add vault --type local --path "$work/repo" --password-command "cat '$work/vault'" --backup-here off
expect 0
[[ "$(field 'd["connection"]')" == connected ]]     || fail "a password command should open the repository"
[[ "$(field 'd["storage"]["secret_sources"]["password"]')" == command ]] || fail "the password should come from the command"
python3 "$bin_dir/secret" get file vault password >/dev/null && fail "a password command's password must not be saved"
ampm --storage vault snapshots;                     expect 0
mv "$work/vault" "$work/vault.locked"
ampm --storage vault snapshots;                     expect 13
[[ "$(field 'd["error"]["code"]')" == credentials_unavailable ]] || fail "a failing password command should be credentials_unavailable"
ampm storage check vault;                           expect 13
ampm storage remove vault --yes;                    expect 0

ampm storage add sso --type s3 --endpoint https://s3.example.invalid --bucket b --region us-east-1 \
  --password-command "echo pw" --aws-profile work --backup-here off --no-check
expect 0
[[ "$(field 'd["storage"]["secret_sources"]')" == "{'password': 'command', 'keys': 'aws_profile'}" ]] \
  || fail "the keys should come from the AWS profile"
# shellcheck disable=SC2016
keys="$(AMPM_STORAGE=sso bash -c 'source "$1/lib.sh" || exit 1; load_env; echo "$AWS_ACCESS_KEY_ID|$AWS_SECRET_ACCESS_KEY|$AWS_SESSION_TOKEN"' _ "$bin_dir")"
[[ "$keys" == "ASIAFAKE|fake secret|tok" ]]         || fail "keys from the AWS profile should reach restic, got '$keys'"
FAKE_SSO_EXPIRED=1 ampm --storage sso status;       expect 0
[[ "$(field 'd["repository_error"]["code"]')" == credentials_unavailable ]] || fail "an expired SSO login should be credentials_unavailable"
[[ "$(field 'd["repository_error"]["hint"]')" == *"aws sso login --profile work"* ]] || fail "an expired SSO login should say how to sign in"
FAKE_SSO_EXPIRED=1 ampm --storage sso snapshots;    expect 13
ampm storage remove sso --yes;                      expect 0

ampm storage add keys --type r2 --account acct --bucket b --password-command "echo pw" \
  --keys-command "printf 'export AWS_ACCESS_KEY_ID=K1\nAWS_SECRET_ACCESS_KEY=\"s 1\"\n'" --backup-here off --no-check
expect 0
# shellcheck disable=SC2016
keys="$(AMPM_STORAGE=keys bash -c 'source "$1/lib.sh" || exit 1; load_env; echo "$AWS_ACCESS_KEY_ID|$AWS_SECRET_ACCESS_KEY|${AWS_SESSION_TOKEN:-}"' _ "$bin_dir")"
[[ "$keys" == "K1|s 1|" ]]                          || fail "keys from a keys command should reach restic, got '$keys'"
ampm storage remove keys --yes;                     expect 0
AMPM_PASSWORD=pw ampm storage add both --type local --path "$work/repo" --password-command "echo pw"
expect 1
[[ "$(field 'd["error"]["message"]')" == *"not both"* ]] || fail "a password and a password command together should be refused"
ampm storage add nokeys --type s3 --endpoint e --bucket b --password-command "echo pw" --no-check
expect 1
[[ "$(field 'd["error"]["message"]')" == *"--aws-profile"* ]] || fail "an s3 storage without keys should suggest --aws-profile"

# Without --json, the same commands print text, and AMPM_JSON=1 turns JSON on.
"$AMPM" status | grep -q '^Snapshots'  || fail "status should print text"
AMPM_JSON=1 "$AMPM" status | python3 -c 'import json,sys; json.load(sys.stdin)' || fail "AMPM_JSON=1 should print JSON"
"$AMPM" </dev/null >/dev/null 2>&1; [[ $? == 2 ]] || fail "ampm with no command and no terminal should exit 2"

# A damaged repository is caught by the drill (last: it breaks the repository).
chmod -R u+w "$work/repo/data"
for f in "$work"/repo/data/*/*; do printf 'garbage' | dd of="$f" bs=1 seek=40 conv=notrunc 2>/dev/null; done
ampm verify --files 50
[[ $rc != 0 ]]                                      || fail "verify should fail on a damaged repository"
[[ "$(field 'd["ok"]')" == False ]]                 || fail "verify on a damaged repository should report ok: false"

echo "command line test passed"
