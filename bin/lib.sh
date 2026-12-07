# Shared helpers, sourced by the other scripts.
# shellcheck shell=bash
BACKUP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# Secrets that aren't in the system keyring, and old-style credentials. Never backed up.
export RESTIC_CONF="${RESTIC_CONF:-$HOME/.config/restic}"
# Your settings, include/exclude lists and storages (no secrets). Backed up with ~/.config.
AMPM_CONF="${AMPM_CONF:-$HOME/.config/ampm}"
STORAGE_DIR="$AMPM_CONF/storage"
export PATH="$HOME/.local/bin:$PATH"

die() { echo "error: $*" >&2; exit 1; }
# die_with CODE HINT MESSAGE: like die, with an exit code and a "hint:" line for what to do.
die_with() { echo "error: $3" >&2; [[ -z "$2" ]] || echo "hint: $2" >&2; exit "$1"; }

# Print the comment block at the top of the calling script when -h/--help is passed.
help_if_asked() {
  local a
  for a in "$@"; do
    if [[ "$a" == -h || "$a" == --help ]]; then
      sed -n '2,/^[^#]/{/^#/!q;s/^# \{0,1\}//;p}' "$0"
      exit 0
    fi
  done
}

# Settings with their defaults. Override any of them in $AMPM_CONF/config
# (see config.example in the repo).
# shellcheck disable=SC2034  # used by the scripts that source this file
load_settings() {
  KEEP_LAST=0
  KEEP_DAILY=7
  KEEP_WEEKLY=4
  KEEP_MONTHLY=12
  KEEP_YEARLY=0
  CHECK_SUBSET=2%
  BACKUP_SCHEDULE=daily
  PRUNE_SCHEDULE="Sun 12:00"
  USE_DEFAULT_LISTS=yes
  NOTIFY=yes
  STORAGE=""          # the current storage; empty means the first one
  LEGACY_BACKUP_HERE=yes   # whether old-style credentials get backups
  if [[ -f "$AMPM_CONF/config" ]]; then
    # shellcheck source=/dev/null
    source "$AMPM_CONF/config"
  fi
}

# "Keep snapshots for" (Settings in bin/ampm, or `ampm config set keep`): presets of
# KEEP_LAST KEEP_DAILY KEEP_WEEKLY KEEP_MONTHLY KEEP_YEARLY.
# The config file keeps the five numbers, so prune.sh and hand-edited configs still work.
keep_values() {
  case "$1" in
    "1 week")   echo "0 7 0 0 0" ;;
    "1 month")  echo "0 7 4 0 0" ;;
    "6 months") echo "0 7 4 6 0" ;;
    "1 year")   echo "0 7 4 12 0" ;;
    *" day"|*" days") echo "0 ${1%% *} 0 0 0" ;;   # a custom number of days
  esac
}
keep_name() { # the preset matching the current settings, "N days", or "custom"
  local p cur="$KEEP_LAST $KEEP_DAILY $KEEP_WEEKLY $KEEP_MONTHLY $KEEP_YEARLY"
  for p in "1 week" "1 month" "6 months" "1 year"; do
    [[ "$(keep_values "$p")" == "$cur" ]] && { echo "$p"; return; }
  done
  if [[ "$cur" =~ ^0\ ([0-9]+)\ 0\ 0\ 0$ ]] && ((BASH_REMATCH[1] > 0)); then
    ((BASH_REMATCH[1] == 1)) && echo "1 day" || echo "${BASH_REMATCH[1]} days"
    return
  fi
  echo custom
}
keep_plain() { # the current policy in words
  local parts=() r n
  ((KEEP_LAST)) && parts+=("the newest $KEEP_LAST")
  for r in DAILY:day WEEKLY:week MONTHLY:month YEARLY:year; do
    n="KEEP_${r%%:*}"; n="${!n}"
    ((n == 1)) && parts+=("one a ${r#*:} for 1 ${r#*:}")
    ((n > 1)) && parts+=("one a ${r#*:} for $n ${r#*:}s")
  done
  local out; out="$(IFS=,; echo "${parts[*]:-nothing}")"; echo "${out//,/, }"
}

# --- Storages ------------------------------------------------------------------
# A storage is a named place backups go (Cloudflare R2, S3, a folder, ...). Its details
# are in $STORAGE_DIR/NAME.conf; its password and keys are in the system keyring (or,
# without one, in $RESTIC_CONF/storage/NAME.secrets). Setting AMPM_STORAGE=NAME picks one
# for a single command, and AMPM_BACKUP_NAME=NAME a different backup name.
# Instead of saving them, a storage can fetch its secrets each time from a command
# (ST_PASSWORD_COMMAND, ST_KEYS_COMMAND: a password manager or vault) or, for S3 keys,
# from an AWS profile (ST_AWS_PROFILE, SSO included). Before storages, credentials lived in $RESTIC_CONF/env: that
# still works, as one unnamed storage, until you move it with bin/storage.sh migrate.

storage_names() {
  local f
  for f in "$STORAGE_DIR"/*.conf; do [[ -f "$f" ]] && basename "$f" .conf; done
  return 0
}
has_legacy() { [[ -f "$RESTIC_CONF/env" ]]; }
is_configured() { [[ -n "$(storage_names)" ]] || has_legacy; }
valid_storage_name() { [[ "$1" =~ ^[a-z0-9][a-z0-9_-]{0,23}$ ]]; }

# read_storage NAME: load its details into ST_* variables.
# shellcheck disable=SC2034  # ST_* are used by the scripts that source this file
read_storage() {
  ST_NAME="$1" ST_KIND="" ST_REPOSITORY="" ST_BACKUP_NAME="main" ST_REGION="auto"
  ST_BACKUP_HERE="yes" ST_SECRETS="file" ST_ACCOUNT="" ST_BUCKET="" ST_ENDPOINT="" ST_PATH=""
  ST_PASSWORD_COMMAND="" ST_KEYS_COMMAND="" ST_AWS_PROFILE=""
  [[ -f "$STORAGE_DIR/$1.conf" ]] || return 1
  # shellcheck source=/dev/null
  source "$STORAGE_DIR/$1.conf"
}

# The restic repository string for the ST_* details.
storage_repository() {
  case "$ST_KIND" in
    r2)    echo "s3:https://$ST_ACCOUNT.r2.cloudflarestorage.com/$ST_BUCKET" ;;
    s3)    local e="$ST_ENDPOINT"; [[ "$e" == *://* ]] || e="https://$e"; echo "s3:${e%/}/$ST_BUCKET" ;;
    local) echo "${ST_PATH/#\~/$HOME}" ;;
    *)     echo "$ST_REPOSITORY" ;;
  esac
}

# Whether the ST_* details have everything their kind needs.
storage_complete() {
  case "$ST_KIND" in
    r2)    [[ -n "$ST_ACCOUNT" && -n "$ST_BUCKET" ]] ;;
    s3)    [[ -n "$ST_ENDPOINT" && -n "$ST_BUCKET" ]] ;;
    local) [[ -n "$ST_PATH" ]] ;;
    *)     [[ -n "$ST_REPOSITORY" ]] ;;
  esac
}

# A short description, e.g. "Cloudflare R2 · restic-backups".
storage_label() {
  case "$ST_KIND" in
    r2)    echo "Cloudflare R2 · $ST_BUCKET" ;;
    s3)    local h="${ST_ENDPOINT#*://}"; echo "S3 · ${h%%/*} · $ST_BUCKET" ;;
    local) echo "Folder · ${ST_PATH/#$HOME/\~}" ;;
    *)     echo "$ST_REPOSITORY" ;;
  esac
}

# write_storage: save the ST_* details to $STORAGE_DIR/$ST_NAME.conf.
write_storage() {
  mkdir -p "$STORAGE_DIR"
  ST_REPOSITORY="$(storage_repository)"
  local k
  {
    echo "# AMPM storage \"$ST_NAME\". Its password and keys are not here: they're in"
    echo "# $( [[ $ST_SECRETS == keyring ]] && echo "your system keyring" || echo "$RESTIC_CONF/storage/$ST_NAME.secrets" ),"
    echo "# or come from the commands or AWS profile below."
    for k in KIND REPOSITORY BACKUP_NAME REGION BACKUP_HERE SECRETS ACCOUNT BUCKET ENDPOINT PATH \
             PASSWORD_COMMAND KEYS_COMMAND AWS_PROFILE; do
      local v="ST_$k"
      printf 'ST_%s=%q\n' "$k" "${!v}"
    done
  } > "$STORAGE_DIR/$ST_NAME.conf.tmp" && mv "$STORAGE_DIR/$ST_NAME.conf.tmp" "$STORAGE_DIR/$ST_NAME.conf"
}

# The storage commands use: AMPM_STORAGE, else STORAGE from the config, else the first one.
# Prints nothing for old-style credentials ($RESTIC_CONF/env), which act as a storage
# called "-legacy" (shown as "old-style") until they're migrated.
LEGACY=-legacy
current_storage() {
  local n="${AMPM_STORAGE:-$STORAGE}"
  [[ "$n" == "$LEGACY" ]] && has_legacy && return 0
  if [[ -n "$n" && -f "$STORAGE_DIR/$n.conf" ]]; then echo "$n"; return; fi
  [[ -n "${AMPM_STORAGE:-}" ]] && die "there's no storage called '$AMPM_STORAGE' (see bin/storage.sh)"
  storage_names | head -n 1
  return 0
}

# The storages backups go to by default: every one marked "back up here".
backup_targets() {
  local n
  has_legacy && [[ "$LEGACY_BACKUP_HERE" != no ]] && echo "$LEGACY"
  while read -r n; do
    read_storage "$n" && [[ "$ST_BACKUP_HERE" != no ]] && echo "$n"
  done < <(storage_names)
  return 0
}

# For backup.sh and prune.sh: run the calling script once per target storage, then exit
# with the worst status. Targets are AMPM_TARGETS (comma-separated, e.g. from --to) or
# every storage marked "back up here". AMPM_STORAGE set means "just this one".
for_each_target() {
  [[ -n "${AMPM_STORAGE:-}" ]] && return 0
  [[ -n "$(storage_names)" || -n "${AMPM_TARGETS:-}" ]] || return 0   # old-style credentials only
  local -a targets t
  if [[ -n "${AMPM_TARGETS:-}" ]]; then
    IFS=',' read -ra targets <<<"$AMPM_TARGETS"
    for t in "${targets[@]}"; do
      [[ $t == old-style ]] && t="$LEGACY"
      [[ ( $t == "$LEGACY" && -f "$RESTIC_CONF/env" ) || -f "$STORAGE_DIR/$t.conf" ]] \
        || die "there's no storage called '$t' (see bin/storage.sh)"
    done
    targets=("${targets[@]/#old-style/$LEGACY}")
    unset AMPM_TARGETS
  else
    mapfile -t targets < <(backup_targets)
  fi
  case ${#targets[@]} in
    0) die "no storage is set to \"back up here\" (change that in bin/ampm > Storage, or use --to NAME)" ;;
    1) export AMPM_STORAGE="${targets[0]}"; return 0 ;;
  esac
  local rc=0 r n
  for n in "${targets[@]}"; do
    AMPM_STORAGE="$n" "$0" "$@"; r=$?
    ((r == 130)) && exit 130                            # cancelled: stop here
    ((r > rc)) && rc=$r
  done
  exit "$rc"
}

# shellcheck disable=SC2034  # AMPM_STORAGE_NAME is used by the scripts that source this file
# "'r2' (Cloudflare R2 · bucket)" for the loaded storage, for progress messages.
loaded_label() {
  if [[ -n "${AMPM_STORAGE_NAME:-}" ]]; then echo "'$AMPM_STORAGE_NAME' ($(storage_label))"
  else echo "old-style credentials"; fi
}

load_env() {
  load_settings
  unset RESTIC_PASSWORD RESTIC_PASSWORD_FILE RESTIC_PASSWORD_COMMAND AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY \
    AWS_SESSION_TOKEN
  local name; name="$(current_storage)" || exit 1
  if [[ -n "$name" ]]; then
    read_storage "$name"
    export RESTIC_REPOSITORY="$ST_REPOSITORY" RESTIC_HOST="${AMPM_BACKUP_NAME:-$ST_BACKUP_NAME}"
    [[ "$ST_REPOSITORY" == s3:* ]] && export AWS_DEFAULT_REGION="$ST_REGION"
    local exports
    exports="$(python3 "$BACKUP_DIR/bin/secret" export "$ST_SECRETS" "$name")" \
      || die "couldn't read the secrets for storage '$name'"
    eval "$exports"
    fetch_secrets "$name"
    [[ -n "${RESTIC_PASSWORD:-}" ]] \
      || die "no password saved for storage '$name' (add it in bin/ampm > Storage)"
    AMPM_STORAGE_NAME="$name"
  elif has_legacy; then
    set -a
    # shellcheck source=/dev/null
    source "$RESTIC_CONF/env"
    set +a
    [[ -n "${AMPM_BACKUP_NAME:-}" ]] && export RESTIC_HOST="$AMPM_BACKUP_NAME"
    AMPM_STORAGE_NAME=""
  else
    die "no storage set up yet, run bin/setup.sh first"
  fi
}

# Where the loaded storage's password and S3 keys come from, as two words, like
# "keyring aws_profile". Each is keyring, file, command or aws_profile; the keys are
# "none" for storages that don't use any.
secret_sources() {
  local pw="$ST_SECRETS" keys=none
  [[ -n "$ST_PASSWORD_COMMAND" ]] && pw="command"
  if [[ -n "$ST_AWS_PROFILE" ]]; then keys=aws_profile
  elif [[ -n "$ST_KEYS_COMMAND" ]]; then keys="command"
  elif [[ $ST_KIND == r2 || $ST_KIND == s3 ]]; then keys="$ST_SECRETS"; fi
  echo "$pw $keys"
}

# The command that prints S3 keys for the loaded storage, if they aren't saved.
keys_command() {
  if [[ -n "$ST_AWS_PROFILE" ]]; then
    printf 'aws configure export-credentials --format process --profile %q' "$ST_AWS_PROFILE"
  else
    printf '%s' "$ST_KEYS_COMMAND"
  fi
}

# fetch_secrets NAME: run the storage's password and keys commands, if it has any, and
# export what they print. A command that fails (a vault that's locked, an AWS SSO
# login that expired) exits 13 with a hint, and a notification for scheduled backups.
SECRET_COMMAND_TIMEOUT="${AMPM_SECRET_TIMEOUT:-60}"
fetch_secrets() {
  local name="$1" out err cmd hint
  err="$(mktemp)"
  if [[ -n "$ST_PASSWORD_COMMAND" ]]; then
    if out="$(run_secret_command "$ST_PASSWORD_COMMAND" 2>"$err")" && [[ -n "$out" ]]; then
      export RESTIC_PASSWORD="$out"
    else
      secrets_failed "$err" "couldn't get the password for storage '$name' from its password command" \
        "unlock your password manager (or check the command: ampm storage list --json), then try again"
    fi
  fi
  cmd="$(keys_command)"
  if [[ -n "$cmd" ]]; then
    if out="$(run_secret_command "$cmd" 2>"$err")" \
        && out="$(printf '%s' "$out" | python3 "$BACKUP_DIR/bin/secret" parse-keys 2>>"$err")"; then
      eval "$out"
    elif [[ -n "$ST_AWS_PROFILE" ]]; then
      hint="sign in: aws sso login --profile $ST_AWS_PROFILE"
      grep -q "could not be found" "$err" && hint="add the profile '$ST_AWS_PROFILE' to ~/.aws/config (aws configure sso), or pick another"
      command -v aws >/dev/null || hint="install the AWS CLI (version 2), which AMPM uses to read the profile"
      secrets_failed "$err" "couldn't get the keys for storage '$name' from AWS profile '$ST_AWS_PROFILE'" "$hint"
    else
      secrets_failed "$err" "couldn't get the keys for storage '$name' from its keys command" \
        "unlock your password manager (or check the command), then try again"
    fi
  fi
  rm -f "$err"
}
# --foreground keeps the terminal usable for vaults that ask for a passphrase there.
run_secret_command() {
  timeout --foreground "$SECRET_COMMAND_TIMEOUT" bash -c "$1"; local rc=$?
  ((rc == 124)) && echo "it didn't finish within ${SECRET_COMMAND_TIMEOUT}s" >&2
  return $rc
}
secrets_failed() { # ERRFILE MESSAGE HINT
  local why
  # 127: the command wasn't found, so unlocking anything won't help.
  grep -q 'command not found' "$1" && set -- "$1" "$2" "install the program it runs, or fix the command (see: ampm storage list --json)"
  why="$(grep -v '^[[:space:]]*$' "$1" | tail -n 1)"; rm -f "$1"
  why="${why#error: }"
  [[ -n "${AMPM_NOTIFY_FAILURE:-}" ]] && notify "$AMPM_NOTIFY_FAILURE: $2${3:+. $3}" 2>/dev/null
  die_with 13 "$3" "$2${why:+ ($why)}"
}

# set_setting KEY VALUE: write KEY=value into $AMPM_CONF/config, replacing the existing
# (or commented-out) line so the file keeps its comments.
set_setting() {
  mkdir -p "$AMPM_CONF"
  [[ -f "$AMPM_CONF/config" ]] || install -m 644 "$BACKUP_DIR/config.example" "$AMPM_CONF/config"
  python3 - "$AMPM_CONF/config" "$1" "$2" <<'PY'
import os, re, sys
path, key, val = sys.argv[1:]
v = f'"{val}"' if re.search(r"[^A-Za-z0-9_.%:,/+-]", val) or not val else val
lines = open(path).read().splitlines(True) if os.path.exists(path) else []
pat = re.compile(rf'^\s*#?\s*{key}=("[^"]*"|\S*)')
for i, line in enumerate(lines):
    m = pat.match(line)
    if m:
        rest = line[m.end():]
        lines[i] = f"{key}={v}{rest if rest.endswith(chr(10)) else rest + chr(10)}"
        break
else:
    if lines and not lines[-1].endswith("\n"): lines[-1] += "\n"
    lines.append(f"{key}={v}\n")
with open(path + ".tmp", "w") as f: f.writelines(lines)
os.replace(path + ".tmp", path)
PY
}

# The include/exclude files in use: the repo defaults (unless USE_DEFAULT_LISTS=no),
# then your own from $AMPM_CONF, if present.
list_files() {
  local name="$1"
  [[ "$USE_DEFAULT_LISTS" == no ]] || echo "$BACKUP_DIR/restic/$name"
  [[ ! -f "$AMPM_CONF/$name" ]] || echo "$AMPM_CONF/$name"
}

# Give people a place to tailor AMPM without editing the repo.
ensure_settings_files() {
  mkdir -p "$AMPM_CONF"
  if [[ ! -f "$AMPM_CONF/config" ]]; then
    install -m 644 "$BACKUP_DIR/config.example" "$AMPM_CONF/config"   # writable even from a read-only install
    echo "Created $AMPM_CONF/config (retention, schedules and more; all optional)"
  fi
  if [[ ! -f "$AMPM_CONF/includes.txt" ]]; then
    cat > "$AMPM_CONF/includes.txt" <<'EOF'
# Extra paths to back up, added to AMPM's defaults (restic/includes.txt in the repo).
# One per line, relative to $HOME. Globs are allowed; missing paths are skipped.
# Examples:
#   Games/saves
#   .local/share/my-app
EOF
    echo "Created $AMPM_CONF/includes.txt (extra paths to back up)"
  fi
  if [[ ! -f "$AMPM_CONF/excludes.txt" ]]; then
    cat > "$AMPM_CONF/excludes.txt" <<'EOF'
# Extra restic exclude patterns, added to AMPM's defaults (restic/excludes.txt in the repo).
# $HOME is expanded. A name with no slash matches anywhere. This is also how you
# drop a default include you don't want. Examples:
#   $HOME/Videos
#   $HOME/Downloads
#   *.mkv
EOF
    echo "Created $AMPM_CONF/excludes.txt (extra things to skip)"
  fi
}

notify() {
  echo "$*" >&2
  if [[ "$NOTIFY" != no ]] && command -v notify-send >/dev/null; then
    notify-send -u critical "AMPM backup" "$*" || true
  fi
}
