#!/usr/bin/env bash
# Manage where backups go. Each storage has a name, its own backup name, and its password
# and keys in your system keyring (or a private file when there's no keyring).
#
#   bin/storage.sh                    list storages (* = current, + = backed up to)
#   bin/storage.sh add                add a storage (asks a few questions)
#   bin/storage.sh add NAME --type r2|s3|local|other [details]   the same, without questions:
#       r2: --account ID --bucket B    s3: --endpoint URL --bucket B [--region R]
#       local: --path DIR              other: --repository REPO
#       any: --backup-name N (default main), --backup-here on|off
#       Secrets come from the environment, never the command line: AMPM_PASSWORD, and for
#       r2/s3 AMPM_ACCESS_KEY_ID and AMPM_SECRET_ACCESS_KEY.
#   bin/storage.sh use NAME           make NAME the current storage (for browsing and restoring)
#   bin/storage.sh here NAME on|off   whether backups go to NAME by default ("back up here")
#   bin/storage.sh check NAME         connect to NAME; exit 10 if its repository doesn't exist yet,
#                                     12 if the password is wrong
#   bin/storage.sh init NAME          create the repository for NAME
#   bin/storage.sh remove NAME        forget NAME and its secrets (the backups in it are kept)
#   bin/storage.sh migrate [NAME]     move old-style credentials (~/.config/restic/env) into a
#                                     storage with its secrets in the keyring
#
# Backups go to every storage marked "back up here"; pick one for a command with
# AMPM_STORAGE=NAME, e.g.  AMPM_STORAGE=usb bin/rs snapshots
set -uo pipefail
source "$(dirname "$0")/lib.sh"
help_if_asked "$@"
load_settings
SECRET=(python3 "$BACKUP_DIR/bin/secret")

short_home() { local p="$1"; [[ "$p" == "$HOME"* ]] && p="~${p#"$HOME"}"; printf '%s' "$p"; }

need_name() {
  [[ -n "${1:-}" ]] || die "which storage? (see bin/storage.sh)"
  [[ -f "$STORAGE_DIR/$1.conf" ]] || die "there's no storage called '$1'"
}

cmd_list() {
  local cur n
  cur="$(current_storage)"
  if has_legacy && [[ -n "$(storage_names)" ]]; then
    printf '%s%s %-12s %-44s (plain-text %s; move it with: bin/storage.sh migrate)\n' \
      "$([[ -z "$cur" ]] && echo '*' || echo ' ')" "$([[ $LEGACY_BACKUP_HERE != no ]] && echo '+' || echo ' ')" \
      "old-style" "" "$(short_home "$RESTIC_CONF/env")"
  fi
  if [[ -z "$(storage_names)" ]]; then
    if has_legacy; then
      echo "Old-style credentials in $RESTIC_CONF/env (one unnamed storage)."
      echo "Move them into the keyring with: bin/storage.sh migrate"
    else
      echo "No storage yet. Add one with: bin/storage.sh add"
    fi
    return
  fi
  while read -r n; do
    read_storage "$n"
    printf '%s%s %-12s %-44s backup name: %s\n' \
      "$([[ $n == "$cur" ]] && echo '*' || echo ' ')" \
      "$([[ $ST_BACKUP_HERE != no ]] && echo '+' || echo ' ')" "$n" "$(storage_label)" "$ST_BACKUP_NAME"
  done < <(storage_names)
}

# save_secrets NAME BACKEND PASSWORD KEY_ID SECRET: store the non-empty values.
save_secrets() {
  local name="$1" backend="$2"
  [[ -z "$3" ]] || printf '%s' "$3" | "${SECRET[@]}" set "$backend" "$name" password || return 1
  [[ -z "$4" ]] || printf '%s' "$4" | "${SECRET[@]}" set "$backend" "$name" aws_key_id || return 1
  [[ -z "$5" ]] || printf '%s' "$5" | "${SECRET[@]}" set "$backend" "$name" aws_secret || return 1
}

cmd_add() {
  local name kind choice key="" secret="" pw pw2 default_name
  echo "Where should backups be stored?"
  echo "  1) Cloudflare R2  (10 GB free, no egress fees)"
  echo "  2) Another S3-compatible service  (Backblaze B2, AWS S3, Wasabi, MinIO, ...)"
  echo "  3) A folder  (USB disk, NAS mount, second drive)"
  echo "  4) Any other restic repository  (sftp:, rest:, ...)"
  read -rp "Choice [1]: " choice
  read_storage ""
  case "${choice:-1}" in
    1) kind=r2 default_name=r2
       echo; echo "Cloudflare R2 details (Dashboard > R2 > your bucket / Manage API tokens):"
       read -rp "  Account ID: " ST_ACCOUNT
       read -rp "  Bucket name: " ST_BUCKET ;;
    2) kind=s3 default_name=s3
       echo
       read -rp "  S3 endpoint URL (e.g. https://s3.us-west-004.backblazeb2.com): " ST_ENDPOINT
       read -rp "  Bucket name: " ST_BUCKET
       read -rp "  Region [auto]: " ST_REGION; ST_REGION="${ST_REGION:-auto}" ;;
    3) kind=local default_name=local
       echo
       read -rp "  Folder (e.g. /media/${USER:-$(id -un)}/usb/ampm): " ST_PATH ;;
    4) kind=other default_name=other
       echo
       echo "  Any restic repository, see https://restic.readthedocs.io/en/stable/030_preparing_a_new_repo.html"
       read -rp "  Repository (e.g. sftp:me@nas:/srv/ampm): " ST_REPOSITORY ;;
    *) die "pick 1, 2, 3 or 4" ;;
  esac
  ST_KIND=$kind
  storage_complete || die "some details were missing, nothing was saved"
  if [[ $kind == r2 || $kind == s3 ]]; then
    read -rp "  Access Key ID: " key
    read -rsp "  Secret Access Key: " secret; echo
  fi
  [[ -f "$STORAGE_DIR/$default_name.conf" ]] && default_name=""
  echo
  while true; do
    read -rp "Name for this storage${default_name:+ [$default_name]}: " name; name="${name:-$default_name}"
    valid_storage_name "$name" || { echo "  Use lowercase letters, digits, - and _ (up to 24)."; continue; }
    [[ -f "$STORAGE_DIR/$name.conf" ]] && { echo "  There's already a storage called $name."; continue; }
    break
  done
  echo
  echo "Backup name: snapshots are filed under it. Reuse the same name when rebuilding a"
  echo "machine; give a second machine that backs up at the same time its own (e.g. laptop)."
  read -rp "  Backup name [main]: " ST_BACKUP_NAME; ST_BACKUP_NAME="${ST_BACKUP_NAME:-main}"
  echo
  echo "Repository password. Use the same one on every machine that shares this storage."
  echo "Store it in a password manager: if you lose it, the backup can't be recovered."
  while true; do
    read -rsp "  Password: " pw; echo
    read -rsp "  Again:    " pw2; echo
    [[ -n "$pw" && "$pw" == "$pw2" ]] && break
    echo "  Passwords were empty or didn't match, try again."
  done

  ST_NAME="$name" ST_SECRETS="$("${SECRET[@]}" probe)" ST_BACKUP_HERE="$(default_backup_here)"
  save_secrets "$name" "$ST_SECRETS" "$pw" "$key" "$secret" || die "couldn't save the secrets"
  write_storage
  if [[ $ST_SECRETS == keyring ]]; then
    echo "Saved storage '$name'. Its password and keys are in your system keyring."
  else
    echo "Saved storage '$name'. No system keyring found, so its password and keys are in"
    echo "$RESTIC_CONF/storage/$name.secrets (readable only by you)."
  fi
  if [[ $ST_BACKUP_HERE == no ]]; then
    echo "Backups don't go to '$name' by default. Pick it for one backup with --to $name,"
    echo "or include it every time with: bin/storage.sh here $name on"
  fi
  [[ -n "$STORAGE" && -f "$STORAGE_DIR/$STORAGE.conf" ]] || set_setting STORAGE "$name"
}

# add NAME --type KIND [details]: add a storage without asking anything (for scripts and agents).
cmd_add_flags() {
  local name="$1" here=""; shift
  valid_storage_name "$name" || die "'$name' isn't a valid storage name (lowercase letters, digits, - and _, up to 24)"
  [[ -f "$STORAGE_DIR/$name.conf" ]] && die "there's already a storage called '$name'"
  read_storage ""
  while (($#)); do
    [[ -n "${2:-}" ]] || die "$1 needs a value"
    case "$1" in
      --type)        ST_KIND="$2" ;;
      --account)     ST_ACCOUNT="$2" ;;
      --bucket)      ST_BUCKET="$2" ;;
      --endpoint)    ST_ENDPOINT="$2" ;;
      --region)      ST_REGION="$2" ;;
      --path)        ST_PATH="$2" ;;
      --repository)  ST_REPOSITORY="$2" ;;
      --backup-name) ST_BACKUP_NAME="$2" ;;
      --backup-here) [[ $2 == on || $2 == off ]] || die "--backup-here is on or off"; here="$2" ;;
      *) die "unknown option '$1' (see bin/storage.sh --help)" ;;
    esac
    shift 2
  done
  case "$ST_KIND" in
    r2|s3|local|other) ;;
    "") die "--type is required: r2, s3, local or other" ;;
    *)  die "--type must be r2, s3, local or other" ;;
  esac
  storage_complete || case "$ST_KIND" in
    r2)    die "r2 needs --account and --bucket" ;;
    s3)    die "s3 needs --endpoint and --bucket" ;;
    local) die "local needs --path" ;;
    *)     die "other needs --repository" ;;
  esac
  [[ -n "${AMPM_PASSWORD:-}" ]] || die "set the repository password in AMPM_PASSWORD"
  local key="" secret=""
  if [[ $ST_KIND == r2 || $ST_KIND == s3 ]]; then
    key="${AMPM_ACCESS_KEY_ID:-}" secret="${AMPM_SECRET_ACCESS_KEY:-}"
    [[ -n "$key" && -n "$secret" ]] || die "set the access keys in AMPM_ACCESS_KEY_ID and AMPM_SECRET_ACCESS_KEY"
  fi
  ST_NAME="$name" ST_SECRETS="$("${SECRET[@]}" probe)"
  case "$here" in on) ST_BACKUP_HERE=yes ;; off) ST_BACKUP_HERE=no ;; *) ST_BACKUP_HERE="$(default_backup_here)" ;; esac
  save_secrets "$name" "$ST_SECRETS" "$AMPM_PASSWORD" "$key" "$secret" || die "couldn't save the secrets"
  write_storage
  [[ -n "$STORAGE" && -f "$STORAGE_DIR/$STORAGE.conf" ]] || set_setting STORAGE "$name"
  echo "✓ Saved storage '$name' ($(storage_label)); backups $( [[ $ST_BACKUP_HERE == yes ]] && echo go || echo "don't go" ) there by default."
}

# New storages join the default backups only if nothing else is backed up yet.
default_backup_here() { [[ -z "$(backup_targets)" ]] && echo yes || echo no; }

# check NAME: 0 connected, 10 no repository yet, 12 wrong password, 1 anything else.
cmd_check() {
  need_name "${1:-}"
  local out rc
  out="$(AMPM_STORAGE="$1" bash -c 'source "$0/bin/lib.sh"; load_env; restic cat config' "$BACKUP_DIR" 2>&1 >/dev/null)"
  rc=$?
  case $rc in
    0)  echo "✓ Connected to '$1'." ;;
    10) echo "There's no repository in '$1' yet." ;;
    12) echo "! Wrong password for the repository in '$1'." ;;
    *)  echo "! Couldn't reach '$1':"; echo "$out" | tail -n 5; rc=1 ;;
  esac
  return $rc
}

cmd_init() {
  need_name "${1:-}"
  AMPM_STORAGE="$1" "$BACKUP_DIR/bin/rs" init && echo "✓ Created a new repository in '$1'."
}

cmd_use() {
  if [[ "${1:-}" == old-style || "${1:-}" == "$LEGACY" ]] && has_legacy; then
    set_setting STORAGE "$LEGACY"; echo "✓ Your old-style credentials are now the current storage."; return
  fi
  need_name "${1:-}"
  set_setting STORAGE "$1"
  echo "✓ '$1' is now the current storage."
}

cmd_here() {
  [[ "$2" == on || "$2" == off ]] || die "usage: bin/storage.sh here NAME on|off"
  local v=yes; [[ $2 == off ]] && v=no
  if [[ "$1" == old-style || "$1" == "$LEGACY" ]] && has_legacy; then
    set_setting LEGACY_BACKUP_HERE "$v"
  else
    need_name "$1"; read_storage "$1"; ST_BACKUP_HERE="$v"; write_storage
  fi
  echo "✓ Backups $( [[ $v == yes ]] && echo "will" || echo "won't" ) go to '$1' by default."
}

cmd_remove() {
  need_name "${1:-}"
  read_storage "$1"
  "${SECRET[@]}" clear "$ST_SECRETS" "$1" || true
  rm -f "$STORAGE_DIR/$1.conf"
  [[ "$STORAGE" == "$1" ]] && set_setting STORAGE ""
  echo "✓ Removed '$1' from AMPM. The backups stored in it were not touched."
}

cmd_migrate() {
  has_legacy || die "there are no old-style credentials in $RESTIC_CONF/env"
  local name="${1:-}" pw=""
  (
    set -a
    # shellcheck source=/dev/null
    source "$RESTIC_CONF/env"
    set +a
    if [[ -n "${RESTIC_PASSWORD_FILE:-}" ]]; then pw="$(cat "$RESTIC_PASSWORD_FILE")" || exit 1
    else pw="${RESTIC_PASSWORD:-}"; fi
    [[ -n "$pw" ]] || die "no password found in the old-style credentials"

    read_storage ""
    local r="$RESTIC_REPOSITORY"
    if [[ "$r" =~ ^s3:https://([^.]+)\.r2\.cloudflarestorage\.com/(.+)$ ]]; then
      ST_KIND=r2 ST_ACCOUNT="${BASH_REMATCH[1]}" ST_BUCKET="${BASH_REMATCH[2]}"
    elif [[ "$r" =~ ^s3:(https?://.+)/([^/]+)$ ]]; then
      ST_KIND=s3 ST_ENDPOINT="${BASH_REMATCH[1]}" ST_BUCKET="${BASH_REMATCH[2]}"
    elif [[ "$r" == /* ]]; then
      ST_KIND=local ST_PATH="$r"
    else
      ST_KIND=other ST_REPOSITORY="$r"
    fi
    [[ -n "$name" ]] || case $ST_KIND in r2) name=r2 ;; s3) name=s3 ;; local) name=local ;; *) name=default ;; esac
    valid_storage_name "$name" || die "'$name' isn't a valid storage name"
    [[ -f "$STORAGE_DIR/$name.conf" ]] && die "there's already a storage called '$name'"
    ST_NAME="$name" ST_BACKUP_NAME="${RESTIC_HOST:-main}" ST_REGION="${AWS_DEFAULT_REGION:-auto}"
    ST_SECRETS="$("${SECRET[@]}" probe)"

    save_secrets "$name" "$ST_SECRETS" "$pw" "${AWS_ACCESS_KEY_ID:-}" "${AWS_SECRET_ACCESS_KEY:-}" \
      || die "couldn't save the secrets"
    write_storage
    echo "Saved storage '$name' ($(storage_label)), secrets in your $( [[ $ST_SECRETS == keyring ]] && echo "system keyring" || echo "private file" )."
    echo "Checking that it works..."
    if ! cmd_check "$name"; then
      "${SECRET[@]}" clear "$ST_SECRETS" "$name"; rm -f "$STORAGE_DIR/$name.conf"
      die "the new storage didn't work, so nothing was changed"
    fi
    set_setting STORAGE "$name"
    local old_pw="${RESTIC_PASSWORD_FILE:-}"
    rm -f "$RESTIC_CONF/env"
    [[ -n "$old_pw" && "$old_pw" == "$RESTIC_CONF"/* ]] && rm -f "$old_pw"
    echo "✓ Moved your credentials into storage '$name' and deleted the old plain-text files."
  )
}

case "${1:-}" in
  "")      cmd_list ;;
  add)     if (($# > 1)); then shift; cmd_add_flags "$@"; else cmd_add; fi ;;
  use)     cmd_use "${2:-}" ;;
  check)   cmd_check "${2:-}" ;;
  init)    cmd_init "${2:-}" ;;
  remove)  cmd_remove "${2:-}" ;;
  migrate) cmd_migrate "${2:-}" ;;
  here)    cmd_here "${2:-}" "${3:-}" ;;
  *)       die "unknown command '$1' (see bin/storage.sh --help)" ;;
esac
