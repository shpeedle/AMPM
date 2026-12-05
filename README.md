# AMPM: A More Portable Machine

[![CI](https://github.com/shpeedle/AMPM/actions/workflows/ci.yml/badge.svg)](https://github.com/shpeedle/AMPM/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

Back up your Linux home folder with [restic](https://restic.net) to Cloudflare R2 (or any S3-compatible storage, a USB disk, or a NAS), and get it all back on a fresh install with three commands.

- **Encrypted on your machine** before upload, with a password only you know.
- **Sensible defaults:** your files, SSH and GPG keys, dotfiles and app config are backed up. `node_modules`, venvs, caches, build output and browser profiles are skipped.
- **Easy to tailor:** add or drop paths and change retention and schedules in `~/.config/ampm/`, without touching the repo.
- **A handful of small bash scripts** around restic, so you can see everything it does.

A typical developer home folder comes to roughly 16 GB of files and **~9 GB stored**, which fits in R2's 10 GB free tier.

## Quick start

You need a Linux machine with bash (tested on Ubuntu; other distros should work). `setup.sh` installs restic for you.

**1. Create storage.** For Cloudflare R2 (free up to 10 GB, with no download fees):

1. Cloudflare dashboard → **R2 Object Storage** → **Create bucket**, e.g. `restic-backups` (location Automatic, Standard storage class).
2. Copy your **Account ID** from the R2 overview page.
3. **R2 → Manage API tokens → Create API token** (an Account API token) with **Object Read & Write** access to only that bucket. Copy the **Access Key ID** and **Secret Access Key**. The secret is only shown once.

Using something else? `setup.sh` also takes any S3-compatible service (Backblaze B2, AWS S3, Wasabi, MinIO) or any [restic repository](https://restic.readthedocs.io/en/stable/030_preparing_a_new_repo.html) (`/media/usb/ampm`, `sftp:me@nas:/srv/ampm`, …).

**2. Get AMPM and back up.** Run this in a normal terminal, because it prompts for input:

```bash
git clone https://github.com/shpeedle/AMPM.git ~/AMPM   # or the wget line below
cd ~/AMPM
bin/setup.sh       # installs restic, asks for storage details + a password, creates the repo
bin/backup.sh      # first backup; later ones only upload what changed
```

After that, `bin/ampm` opens a menu for everything else.

**3. Save these in your password manager.** They're stored only in `~/.config/restic/`, which is **not** backed up, and you need them to restore:

- the storage details (for R2: Account ID, bucket name, Access Key ID, Secret Access Key)
- the **repository password**. If you lose it, the backup cannot be recovered.

Backups only run when you start them. To run them on a schedule instead (daily backup and weekly cleanup by default), use `bin/setup.sh --timers`. `bin/setup.sh --remove-timers` turns the schedule off.

## Restore onto a new machine

Fresh Ubuntu doesn't ship with git, so download the scripts as an archive:

```bash
wget -qO- https://github.com/shpeedle/AMPM/archive/main.tar.gz | tar xz
cd AMPM-main
bin/setup.sh                 # same storage details + same password; connects to the existing repo
bin/restore.sh --dry-run -v  # optional: preview
bin/restore.sh               # restores the latest snapshot into $HOME
```

Then log out and back in, and reinstall dependencies in the projects you use (`npm install`, `uv sync`, …).

- The username can differ: `/home/<old-user>/…` is restored into the new `$HOME`.
- Your AMPM settings in `~/.config/ampm/` come back with the restore.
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

`bin/setup.sh` creates three files in `~/.config/ampm/`. They're all optional, and they're backed up, so they follow you to new machines.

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
| `KEEP_LAST` / `KEEP_DAILY` / `KEEP_WEEKLY` / `KEEP_MONTHLY` / `KEEP_YEARLY` | `0` / `7` / `4` / `12` / `0` | What `bin/prune.sh` keeps. `0` turns a rule off. |
| `CHECK_SUBSET` | `2%` | Share of stored data re-downloaded and verified after each prune |
| `BACKUP_SCHEDULE` | `daily` | When the backup timer fires ([systemd calendar syntax](https://www.freedesktop.org/software/systemd/man/latest/systemd.time.html#Calendar%20Events)) |
| `PRUNE_SCHEDULE` | `Sun 12:00` | When the prune timer fires |
| `USE_DEFAULT_LISTS` | `yes` | `no` = use only your own include/exclude lists |
| `NOTIFY` | `yes` | Desktop notification when a scheduled run fails |

To check what a change does before uploading anything, run `bin/backup.sh --dry-run -v`. After changing a schedule, run `bin/setup.sh --timers` again.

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
```

## Several machines

Snapshots are grouped under a **backup name** (`RESTIC_HOST` in `~/.config/restic/env`, default `main`) rather than the hostname. A rebuilt machine that reuses `main` continues the same history. If two machines should both back up at the same time, give the second one its own name (e.g. `laptop`). Restore it with `RESTIC_HOST=laptop bin/restore.sh`, or pass a snapshot ID.

## Snapshots and space

Snapshots share data: each one only adds the files that changed since the one before. Deleting an old snapshot frees only the data no remaining snapshot uses (files you've since deleted or changed), so it often frees less than its listed size. `bin/rs stats --mode raw-data` shows what you're actually paying for.

If you keep only 1 snapshot, a file you delete by mistake is gone after the next backup. `--keep 2` or `--keep 3` costs little and gives you a way back.

## Where things live

| Path | Contents | Backed up? |
|---|---|---|
| `~/.config/restic/env`, `password` | Repository location, keys, password (mode 600) | **No.** Keep these in your password manager. |
| `~/.config/ampm/` | Your settings and include/exclude lists | Yes |
| `~/.config/systemd/user/restic-*` | Timers, if you turned them on | Yes |
| This repo | The scripts and default lists | Yes, if it's under `~/repos` |

## Contributing

Issues and pull requests are welcome; see [CONTRIBUTING.md](CONTRIBUTING.md). Please report security problems privately through the repo's **Security → Report a vulnerability** page, not in a public issue.

## License

[MIT](LICENSE)
