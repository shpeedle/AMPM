# AMPM: A More Portable Machine

[![CI](https://github.com/shpeedle/AMPM/actions/workflows/ci.yml/badge.svg)](https://github.com/shpeedle/AMPM/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

![AMPM: the dashboard, a restore drill, retention settings, and the command line refusing to overwrite without --yes](docs/demo.gif)

Back up your Linux home folder with [restic](https://restic.net) to Cloudflare R2 (or any S3-compatible storage, a USB disk, or a NAS), and get it all back on a fresh install with three commands.

- **Encrypted on your machine** before upload, with a password only you know.
- **Sensible defaults:** your files, SSH and GPG keys, dotfiles and app config are backed up. `node_modules`, venvs, caches, build output and browser profiles are skipped.
- **Easy to tailor:** add or drop paths and change retention and schedules from the dashboard (or `~/.config/ampm/`), without touching the repo.
- **Back up to one place or several:** Cloudflare R2, S3, a USB disk. Pick for each backup, or set defaults. Passwords and keys live in your system keyring, not in plain-text files.
- **A handful of small bash scripts** around restic, so you can see everything it does.

A typical developer home folder comes to roughly 16 GB of files and **~9 GB stored**, which fits in R2's 10 GB free tier.

## Quick start

You need a Linux machine with bash (tested on Ubuntu; other distros should work). `setup.sh` installs restic for you.

**1. Create storage.** For Cloudflare R2 (free up to 10 GB, with no download fees):

1. Cloudflare dashboard → **R2 Object Storage** → **Create bucket**, e.g. `restic-backups` (location Automatic, Standard storage class).
2. Copy your **Account ID** from the R2 overview page.
3. **R2 → Manage API tokens → Create API token** (an Account API token) with **Object Read & Write** access to only that bucket. Copy the **Access Key ID** and **Secret Access Key**. The secret is only shown once.

Using something else? `setup.sh` also takes any S3-compatible service (Backblaze B2, AWS S3, Wasabi, MinIO) or any [restic repository](https://restic.readthedocs.io/en/stable/030_preparing_a_new_repo.html) (`/media/usb/ampm`, `sftp:me@nas:/srv/ampm`, …).

**2. Install AMPM and back up.**

```bash
curl -fsSL https://github.com/shpeedle/AMPM/releases/latest/download/install.sh | bash
```

The installer needs no sudo. It downloads the latest release, checks it against the release's published SHA256 checksums, and puts AMPM in `~/.local/share/ampm` with an `ampm` command in `~/.local/bin`. If you have the [GitHub CLI](https://cli.github.com), it also checks GitHub's build attestation, which proves the release was built from this repo. Prefer to read it first? Download [`install.sh`](install.sh), look it over, and run `bash install.sh`. `bash install.sh --uninstall` removes AMPM again; your settings and backups stay.

**On Nix or NixOS**, use the flake instead:

```bash
nix run github:shpeedle/AMPM               # try it
nix profile install github:shpeedle/AMPM   # install it
```

or add it to your configuration (it brings restic, Python and the keyring bindings with it):

```nix
# flake.nix inputs:
ampm.url = "github:shpeedle/AMPM";
# NixOS (environment.systemPackages) or home-manager (home.packages):
ampm.packages.${pkgs.stdenv.hostPlatform.system}.default
```

There's also `ampm.overlays.default`, which adds `pkgs.ampm`. Scheduled backups need `ampm` installed (not just `nix run`), so they keep working after upgrades and garbage collection.

Then, in a normal terminal (it asks questions):

```bash
ampm               # the dashboard: pick "Set up AMPM" (restic, storage, password), then "Back up now"
```

Or without the dashboard: `~/.local/share/ampm/bin/setup.sh`, then `ampm backup`. You can also just `git clone` this repo and run `bin/setup.sh` from it.

**3. Save these in your password manager.** They're kept in your system keyring (or, without one, a private file in `~/.config/restic/`), neither of which is backed up, and you need them to restore:

- the storage details (for R2: Account ID, bucket name, Access Key ID, Secret Access Key)
- the **repository password**. If you lose it, the backup cannot be recovered.

Backups only run when you start them. To run them on a schedule instead (daily backup and weekly cleanup by default), use `ampm schedule on` (or the dashboard). `ampm schedule off` turns the schedule off.

## Restore onto a new machine

```bash
curl -fsSL https://github.com/shpeedle/AMPM/releases/latest/download/install.sh | bash   # or wget -qO- … | bash
~/.local/share/ampm/bin/setup.sh   # same storage details + same password; connects to the existing repo
ampm restore latest --dry-run      # optional: preview
ampm restore latest --yes          # restores the latest snapshot into $HOME
```

Then log out and back in, and reinstall dependencies in the projects you use (`npm install`, `uv sync`, …).

- The username can differ: `/home/<old-user>/…` is restored into the new `$HOME`.
- Your AMPM settings and your list of storages in `~/.config/ampm/` come back with the restore. Secrets don't: open **Storage** in `bin/ampm` and enter the password and keys for any other storage you want to use on this machine.
- Don't run `bin/backup.sh` (or turn on timers) on the new machine until after restoring, or `latest` will become a snapshot of an empty home folder.

<details>
<summary>Restoring without AMPM, using only restic</summary>

Download restic from <https://github.com/restic/restic/releases>, then:

```bash
export RESTIC_REPOSITORY=s3:https://<ACCOUNT_ID>.r2.cloudflarestorage.com/<BUCKET>
export AWS_ACCESS_KEY_ID=… AWS_SECRET_ACCESS_KEY=… AWS_DEFAULT_REGION=auto
restic snapshots                                       # prompts for the password; note the old home path
restic restore latest:/home/<old-user> --target ~ --host main
```

</details>

## Make it yours

The easiest way is **Settings** in `bin/ampm`. It's a checklist of the default paths you can turn on or off, with room to add your own paths and skip patterns. It also has retention, verification and schedules: change values with `←→`, or press enter to type one. Every change is checked and saved straight away, and a new schedule takes effect when you leave Settings.

Under the hood, `bin/setup.sh` creates three files in `~/.config/ampm/`. They're all optional, and they're backed up, so they follow you to new machines.

| File | What it's for |
|---|---|
| `includes.txt` | Extra paths to back up, relative to `$HOME`, e.g. `Games/saves` |
| `excludes.txt` | Extra things to skip, e.g. `$HOME/Videos` or `*.mkv`. This is also how you drop one of the defaults. |
| `config` | Retention, verification and schedules (see below) |

The defaults are in [`restic/includes.txt`](restic/includes.txt) and [`restic/excludes.txt`](restic/excludes.txt). Roughly:

- **Backed up:** `repos`, `Documents`, `Desktop`, `Downloads`, `Pictures`, `Music`, `Videos`, `Templates`, loose `~/*.sh` / `~/*.yml`; `~/.ssh`, `~/.gnupg`, GNOME keyrings; shell rc files and history, `.gitconfig*`, `.tmux.conf`, `.npmrc`, `~/.config`, fonts, `~/.claude`, `~/.codex`
- **Skipped:** `node_modules`, venvs, `target`, `.next` and other build output; anything tagged with `CACHEDIR.TAG`; `*.iso`; Chrome, Slack and Discord profiles (signing in again restores them); Docker database volumes; `~/.config/restic`

Settings in `~/.config/ampm/config` (the full list with comments is in [`config.example`](config.example)):

| Setting | Default | Meaning |
|---|---|---|
| `KEEP_LAST` / `KEEP_DAILY` / `KEEP_WEEKLY` / `KEEP_MONTHLY` / `KEEP_YEARLY` | `0` / `7` / `4` / `12` / `0` | What `bin/prune.sh` keeps. `0` turns a rule off. "Keep snapshots for" in the Settings screen sets these for you (1 week, 1 month, 6 months, 1 year or any number of days). |
| `CHECK_SUBSET` | `2%` | Share of stored data re-downloaded and verified after each prune |
| `BACKUP_SCHEDULE` | `daily` | When the backup timer fires ([systemd calendar syntax](https://www.freedesktop.org/software/systemd/man/latest/systemd.time.html#Calendar%20Events)) |
| `PRUNE_SCHEDULE` | `Sun 12:00` | When the prune timer fires |
| `USE_DEFAULT_LISTS` | `yes` | `no` = use only your own include/exclude lists |
| `NOTIFY` | `yes` | Desktop notification when a scheduled run fails |

To check what a change does before uploading anything, run `bin/backup.sh --dry-run -v`. A new schedule takes effect straight away when you change it in the dashboard or with `ampm config set`.

## Everyday commands

The easiest way is **`bin/ampm`**, a full-screen terminal dashboard. It shows your storage, last backup, snapshot count and schedule at the top, a menu on the left, and on the right what the selected action does. When you run an action, its live output appears in that same panel, including a progress bar for backups. It asks before anything is deleted or overwritten.

Keys: `↑↓` (or `j`/`k`) to move, `enter` to select, `esc` to go back, `x` to cancel a running job, `q` to quit. It needs a window of at least 78×24.

Every menu item runs one of the scripts below, which you can also use directly. Every script takes `--help`. `bin/rs` is plain restic with your credentials loaded.

```bash
bin/backup.sh                    # back up now
bin/backup.sh --keep 2           # back up, then delete all but the newest 2 snapshots
bin/backup.sh --dry-run -v       # show what would be backed up
bin/prune.sh                     # apply the retention policy and verify a sample of the data
bin/prune.sh --dry-run           # show what the retention policy would delete
bin/forget.sh                    # list snapshots
bin/forget.sh 1a2b3c4d           # delete a snapshot and free its space (asks first)
bin/rs snapshots                 # list backups
bin/rs ls latest                 # browse the latest snapshot
bin/rs restore latest --include /home/me/Documents/foo.pdf --target /tmp/r   # get one file back
bin/rs stats --mode raw-data     # space actually used in storage
bin/storage.sh                   # list your storages (more below)
```

## For scripts and AI agents

`bin/ampm` with a command is a command line made for automation: every command takes `--json` and prints one JSON document, nothing ever prompts, and anything that deletes or overwrites prints its plan and exits 3 until you add `--yes`.

```bash
bin/ampm status --json
bin/ampm backup --json
bin/ampm find report.pdf --json
bin/ampm restore latest --path Documents/report.pdf --target /tmp/r --json
bin/ampm commands --json        # every command, exit code and setting, for an agent to read
```

See [AGENTS.md](AGENTS.md) for the exit codes, how to pass secrets, and common tasks. Point your coding agent at it.

## Storages, backup names and secrets

A **storage** is a named place backups go: Cloudflare R2, any S3-compatible service, a folder (USB disk, NAS mount) or any restic repository. Manage them in **Storage** in `bin/ampm`, or with `bin/storage.sh`:

```bash
bin/storage.sh                 # list them (* = current, + = backed up to)
bin/storage.sh add             # add one (asks a few questions)
bin/storage.sh use usb         # browse and restore from "usb"
bin/storage.sh here usb on     # include "usb" in backups by default
bin/backup.sh --to r2,usb      # back up to these storages, just this once
bin/storage.sh remove usb      # forget it and its secrets (the backups in it are kept)
AMPM_STORAGE=usb bin/rs snapshots   # use a storage for one command
```

- **Choose where each backup goes.** With more than one storage, **Back up now** in `bin/ampm` asks which ones to use, with your defaults ticked. The defaults are the storages switched to "back up here" in **Storage**. Scheduled backups and clean-ups use those defaults. A new storage starts switched off if something is already being backed up, so adding one never changes where backups go.
- Browsing, restoring and deleting use the **current** storage.
- **Backup names.** Each storage files its snapshots under a backup name (default `main`) rather than the hostname, so a rebuilt machine that reuses `main` continues the same history. Change it to start a new backup set: the old snapshots stay, and `AMPM_BACKUP_NAME=main bin/restore.sh` (or a snapshot ID) still restores them. If two machines back up to the same storage at the same time, give each its own name (e.g. `laptop`).
- **Secrets** (the repository password and access keys) go into your system keyring (GNOME Keyring, KWallet or any Secret Service). They're only loaded into memory while a command runs. Without a keyring, they go to `~/.config/restic/storage/<name>.secrets`, readable only by you. Scheduled backups need the keyring unlocked, which it is while you're logged in.
- **Or keep secrets in your own vault.** A storage can fetch them each time instead of saving them: the password from a command, and S3 keys from an AWS CLI profile (SSO included) or a command. Pick "Password from" and "Access keys from" in **Storage**, or:

  ```bash
  ampm storage add s3 --type s3 --endpoint https://s3.us-east-1.amazonaws.com --bucket my-backups --region us-east-1 \
    --aws-profile work \
    --password-command 'aws secretsmanager get-secret-value --secret-id ampm/s3 --query SecretString --output text'
  ```

  Any command that prints the password works: `op read op://Private/ampm/password`, `pass show ampm`, `vault kv get -field=password secret/ampm`, `bw get password ampm`. A keys command prints AWS `credential_process` JSON, or `AWS_ACCESS_KEY_ID=…` / `AWS_SECRET_ACCESS_KEY=…` (and `AWS_SESSION_TOKEN=…`) lines. Only the commands and profile name are kept in `~/.config/ampm/storage/`, so put no secrets in them.

  **This needs someone to be there.** An SSO login expires (often after 8–12 hours), and a password manager may lock. When a scheduled backup can't get its secrets, it stops, shows a desktop notification, and `ampm status` says what to run (like `aws sso login --profile work`). If you want backups to run reliably without you, use a key that can only reach the backup bucket, kept somewhere that's readable without you, like the system keyring. Also, restic doesn't refresh keys while it runs, so a first large upload can outlast a short session. If it stops, sign in again and run the backup again: it picks up where it left off.
- **Upgrading from an older AMPM?** Your `~/.config/restic/env` keeps working. To move it into the keyring and delete the plain-text files, pick it in **Storage** or run `bin/storage.sh migrate`.

## Check that your backups work

A backup you've never restored is a hope, not a backup. **Check my backups** in the dashboard, or `ampm verify`, runs a restore drill without touching your home folder:

1. restic checks that the repository is consistent;
2. 20 random files from your latest snapshot are restored into a temporary folder, and restic re-reads every byte against the snapshot;
3. any of those files you haven't changed since the backup is compared byte for byte with the one on disk.

`ampm verify --files 100 --read-data 5%` samples more files and also re-downloads 5% of all stored data. Scheduled clean-ups already check a sample of the data afterwards (see `CHECK_SUBSET`).

## Snapshots and space

Snapshots share data: each one only adds the files that changed since the one before. Deleting an old snapshot frees only the data no remaining snapshot uses (files you've since deleted or changed), so it often frees less than its listed size. `bin/rs stats --mode raw-data` shows what you're actually paying for.

If you keep only 1 snapshot, a file you delete by mistake is gone after the next backup. `--keep 2` or `--keep 3` costs little and gives you a way back.

## Where things live

| Path | Contents | Backed up? |
|---|---|---|
| System keyring | Each storage's repository password and access keys (unless they come from a command or AWS profile) | **No.** Keep these in your password manager. |
| `~/.config/restic/` | Secrets when there's no keyring, and old-style credentials (mode 600) | **No** |
| `~/.config/ampm/storage/` | Your storages: where each one is and its backup name (no secrets) | Yes |
| `~/.config/ampm/` | Your settings and include/exclude lists | Yes |
| `~/.config/systemd/user/restic-*` | Timers, if you turned them on | Yes |
| This repo | The scripts and default lists | Yes, if it's under `~/repos` |

## Contributing

Questions and ideas are welcome in [Discussions](https://github.com/shpeedle/AMPM/discussions), bug reports in [Issues](https://github.com/shpeedle/AMPM/issues), and pull requests too; see [CONTRIBUTING.md](CONTRIBUTING.md) and the [code of conduct](CODE_OF_CONDUCT.md). Please report security problems privately through the repo's **Security → Report a vulnerability** page, not in a public issue.

## License

[MIT](LICENSE)
