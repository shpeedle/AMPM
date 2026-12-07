# AMPM for AI agents

AMPM backs up a Linux home folder with restic. Use its command line: `bin/ampm COMMAND --json`
(or `ampm` if it's on the PATH). Don't run `bin/ampm` with no command: that's the
dashboard for people, and without a terminal it just exits 2.

## Start here

```bash
bin/ampm commands --json   # every command, its arguments, exit codes and settings
bin/ampm status --json     # is it set up, where backups go, last backup, retention, schedule
```

## Rules of the road

- **Output.** With `--json` (or `AMPM_JSON=1`), stdout is exactly one JSON document.
  Success is `{"ok": true, ...}`; failure is `{"ok": false, "error": {"code", "message", "hint"}}`.
  Progress and logs go to stderr.
- **Nothing prompts.** `restore`, `forget`, `prune` and `storage remove` change nothing without
  `--yes`: they exit 3 (`confirmation_required`) and include the plan (what would be written or
  deleted). Show the plan to the person and only rerun with `--yes` if they agree. Every one of
  them also takes `--dry-run`.
- **Secrets never go on the command line.** For `storage add`, pass the repository password on
  stdin (`--password-stdin`) or in `AMPM_PASSWORD`, and S3/R2 keys in `AMPM_ACCESS_KEY_ID` and
  `AMPM_SECRET_ACCESS_KEY`. Never print them or write them to files.
- **Or don't save secrets at all.** `storage add --password-command CMD` runs CMD (a password
  manager or vault) each time; `--aws-profile NAME` gets S3 keys from the AWS CLI (SSO
  included), and `--keys-command CMD` from any command. `storage list` shows each storage's
  `secret_sources`. If the command fails (a locked vault, an expired SSO login), commands exit 13
  `credentials_unavailable` and `error.hint` says what the person needs to do (e.g.
  `aws sso login --profile work`). Ask them; don't try to sign in for them.
- **Pick a storage** for one command with `--storage NAME`.

## Exit codes

| Code | `error.code` | Meaning |
|---|---|---|
| 0 | | ok |
| 1 | `failed` | anything else; read `error.message` |
| 2 | `usage` | bad command or value |
| 3 | `confirmation_required` | rerun with `--yes` (after the person agrees) |
| 4 | `not_found` | no such snapshot, storage, path or setting |
| 5 | `not_configured` | no storage yet (`storage add`), or restic isn't installed |
| 10 | `no_repository` | the storage has no repository yet (`storage init NAME`) |
| 11 | `repository_locked` | another backup or clean-up is running |
| 12 | `wrong_password` | the saved password doesn't open the repository |
| 13 | `credentials_unavailable` | the storage's password or keys command failed: a locked vault or an expired AWS login; see `error.hint` |
| 130 | `cancelled` | interrupted |

## Common tasks

```bash
# Set up: a folder, or R2 (account ID and bucket from the Cloudflare dashboard)
printf '%s\n' "$PASSWORD" | bin/ampm storage add usb --type local --path /media/me/usb/ampm --password-stdin --init --json
AMPM_PASSWORD=… AMPM_ACCESS_KEY_ID=… AMPM_SECRET_ACCESS_KEY=… \
  bin/ampm storage add r2 --type r2 --account ACCOUNT_ID --bucket BUCKET --init --json
# Or S3 with keys from an AWS SSO profile and the password from a vault (nothing saved)
bin/ampm storage add s3 --type s3 --endpoint https://s3.us-east-1.amazonaws.com --bucket BUCKET --region us-east-1 \
  --aws-profile work --password-command 'op read op://Private/ampm/password' --init --json

bin/ampm backup --json                       # back up now
bin/ampm snapshots --json                    # list snapshots
bin/ampm find 'report*.pdf' --json           # which snapshots have a file
bin/ampm ls latest Documents --json          # browse (paths are relative to the home folder)
bin/ampm restore latest --path Documents/report.pdf --target /tmp/restored --json   # get one file back safely
bin/ampm restore latest --json               # plan for restoring everything (exit 3); add --yes to do it
bin/ampm verify --json                       # restore drill: check the repository, restore 20 random files to a temp folder
bin/ampm prune --dry-run --json              # what the retention policy would delete
bin/ampm config set keep "6 months" --json   # or "30 days"; see `config get`
bin/ampm include add Games/saves --json      # back up another folder
bin/ampm exclude add '*.iso' --json          # skip something
bin/ampm schedule on --json                  # daily backups with systemd timers
```

Restoring into a separate `--target` folder and copying back what's needed is the safest way
to recover a few files.

## Working on AMPM itself

See [CONTRIBUTING.md](CONTRIBUTING.md). The command line is `bin/ampm-cli` (Python, standard
library only); it calls the bash scripts in `bin/`, which also power the dashboard. Run every
test in a throwaway container with `test/container.sh`.
