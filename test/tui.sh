#!/usr/bin/env bash
# Drives the bin/ampm dashboard in tmux against a throwaway home folder and local
# repository, and checks the Settings screen's "Keep snapshots for" row.
#
#   test/tui.sh     needs tmux, restic and python3; touches nothing outside a temp dir
set -euo pipefail
repo_dir="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
sess="ampm-tui-$$"
export TMUX_TMPDIR="$work"            # a private tmux server
trap 'tmux kill-server 2>/dev/null || true; rm -rf "$work"' EXIT
fail() { echo "FAIL: $*" >&2; echo "--- screen ---" >&2; screen >&2; exit 1; }

home="$work/home"; conf="$home/.config/restic"
mkdir -p "$conf" "$home/.config/ampm" "$home/Documents"
echo hello > "$home/Documents/a.txt"
echo test-password > "$conf/password"
cat > "$conf/env" <<ENV
RESTIC_REPOSITORY=$work/repo
RESTIC_PASSWORD_FILE=$conf/password
RESTIC_HOST=main
ENV
export HOME="$home" AMPM_SECRET_BACKEND=file
"$repo_dir/bin/rs" init >/dev/null
cfg="$home/.config/ampm/config"

screen() { tmux capture-pane -p -t "$sess"; }
wait_for() { # wait_for REGEX: until the screen shows it (5 s)
  local i
  for ((i = 0; i < 50; i++)); do screen | grep -qE -- "$1" && return 0; sleep 0.1; done
  fail "screen never showed: $1"
}
key() { tmux send-keys -t "$sess" "$@"; sleep 0.2; }
kept() { grep -E '^KEEP_' "$cfg" | cut -d'#' -f1 | tr -d ' ' | tr '\n' ' '; }

tmux new-session -d -s "$sess" -x 140 -y 40 "$repo_dir/bin/ampm"
wait_for "Back up now"

# Open Settings and go to the "Keep snapshots for" row.
for ((i = 0; i < 20; i++)); do screen | grep -qE '▌ Settings ' && break; key Down; done
key Enter
wait_for "Keep snapshots for"
for ((i = 0; i < 10; i++)); do screen | grep -qE '▌ Keep snapshots for' && break; key Down; done
wait_for "▌ Keep snapshots for +‹ 1 year ›"

# ←→ steps through the simple choices and saves them.
key Left
wait_for "‹ 6 months ›"
[[ "$(kept)" == "KEEP_LAST=0 KEEP_DAILY=7 KEEP_WEEKLY=4 KEEP_MONTHLY=6 KEEP_YEARLY=0 " ]] || fail "6 months saved as: $(kept)"
key Right; key Right
wait_for "‹ 1 week ›"

# Enter types a number of days, shown with a "days" suffix; it starts from the current days.
key Enter
wait_for "Keep snapshots for +7▏ days"
key BSpace
key -l 30
wait_for "30▏ days"
key Enter
wait_for "‹ 30 days ›"
[[ "$(kept)" == "KEEP_LAST=0 KEEP_DAILY=30 KEEP_WEEKLY=0 KEEP_MONTHLY=0 KEEP_YEARLY=0 " ]] || fail "30 days saved as: $(kept)"

# Anything but a positive whole number is refused, and nothing is saved.
key Enter; key BSpace; key BSpace
key -l 0
key Enter
wait_for "Enter a number of days"
key Escape
wait_for "‹ 30 days ›"
[[ "$(kept)" == *"KEEP_DAILY=30 "* ]] || fail "a refused value changed the config: $(kept)"

# Rules written by hand show as "custom".
sed -i 's/^KEEP_LAST=0/KEEP_LAST=3/' "$cfg"
key Escape                                   # back to the menu, then in again to reload
wait_for "▌ Settings "
key Enter
wait_for "Keep snapshots for +custom"

# Storage form: an S3 storage whose keys come from an AWS profile and whose password
# comes from a command saves no secrets, only the profile and command.
key Escape
wait_for "▌ Settings "
key Up
wait_for "▌ Storage "
key Enter
wait_for "Add storage"
for ((i = 0; i < 10; i++)); do screen | grep -qE '▌ +\+ Add storage' && break; key Down; done
key Enter
wait_for "▌ Name"
key Enter; key -l s3sso; key Enter
key Down; key Right                                    # Type: Cloudflare R2 → S3-compatible
wait_for "Type +‹ S3-compatible ›"
key Down; key Enter; key -l https://s3.us-east-1.amazonaws.com; key Enter
key Down; key Enter; key -l bucket; key Enter
key Down; key Enter; key BSpace; key BSpace; key BSpace; key BSpace; key -l us-east-1; key Enter
key Down; key Right                                    # Access keys from: AWS profile
wait_for "Access keys from +‹ An AWS profile"
wait_for "AWS profile +not set|AWS profile *$"
key Down; key Enter; key -l work; key Enter
key Down; key Right                                    # Password from: a command
wait_for "Password from +‹ A command"
key Down; key Enter; key -l "echo pw"; key Enter
wait_for "Password command +echo pw"
for ((i = 0; i < 10; i++)); do screen | grep -qE '▌ +Save and connect' && break; key Down; done
key Enter
sleep 1
conf_file="$home/.config/ampm/storage/s3sso.conf"
[[ -f "$conf_file" ]] || fail "the storage wasn't saved"
grep -qx "ST_AWS_PROFILE=work" "$conf_file" || fail "the AWS profile wasn't saved: $(cat "$conf_file")"
grep -qxF 'ST_PASSWORD_COMMAND=echo\ pw' "$conf_file" || fail "the password command wasn't saved: $(cat "$conf_file")"
[[ ! -s "$conf/storage/s3sso.secrets" ]] || fail "no secrets should be saved: $(cat "$conf/storage/s3sso.secrets")"

echo "dashboard test passed"
