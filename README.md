# AMPM: A More Portable Machine

Back up my home folder with [restic](https://restic.net) to Cloudflare R2, and restore it onto a fresh Ubuntu install on any of my machines.

Everything is encrypted on this machine before upload, with a password only I know.

## What's backed up

The list is in `restic/includes.txt`, and `restic/excludes.txt` trims it down. Roughly:

- **Data:** `repos`, `Documents`, `Desktop`, `Downloads`, `Pictures`, `Music`, `Videos`, loose `~/*.sh` and `~/*.yml` files
- **Secrets:** `~/.ssh`, `~/.gnupg`, GNOME keyrings
- **Config:** shell rc files and history, `.gitconfig*`, `.tmux.conf`, `.npmrc`, `~/.config`, fonts, `~/.claude`, `~/.codex`
- **Not backed up:** `node_modules`, venvs, `target`, `.next` and other build output; `.cache`; `Games` and Steam; toolchains (`go`, `.rustup`, `.nvm`, `.cargo`); `*.iso`; Chrome, Slack and Discord profiles (signing in restores them); Docker DB volumes

The first measurement was about 16 GB of files, **~9 GB stored** after compression, which fits in R2's 10 GB free tier.

## What to keep in your password manager

You need these four values to restore onto a new machine. They are stored only in `~/.config/restic/`, which is **not** backed up.

1. R2 **Account ID** and **bucket name**
2. R2 **Access Key ID** and **Secret Access Key**
3. The **restic repository password**. If you lose it, the backup cannot be recovered.

## One-time: create the R2 bucket and API token

1. Cloudflare dashboard → **R2 Object Storage** → **Create bucket**. Name it e.g. `restic-backups`, leave location as Automatic, and use the Standard storage class.
2. On the R2 overview page, copy your **Account ID** (right sidebar).
3. **R2 → Manage API tokens → Create API token** (an Account API token):
   - Permissions: **Object Read & Write**
   - Specify bucket: only `restic-backups`
   - TTL: forever
4. Copy the **Access Key ID** and **Secret Access Key**. The secret is only shown once.

## First machine: start backing up

Run these in a normal terminal, because they prompt for input:

```bash
cd ~/repos/laptop-to-new-pc
bin/setup.sh            # installs restic, asks for R2 details + password, creates the repo
bin/backup.sh           # first backup (uploads ~9 GB)
```

Backups are manual: run `bin/backup.sh` whenever you want a new snapshot (it only uploads changes), and `bin/prune.sh` now and then to drop old snapshots. If you ever want them on a schedule, `bin/setup.sh --timers` installs a daily backup and weekly prune; `systemctl --user disable --now restic-backup.timer restic-prune.timer` turns them off again.

## New Ubuntu install: get everything back

Fresh Ubuntu doesn't ship with git, so download the scripts as an archive (public repo, no login needed):

```bash
wget -qO- https://github.com/shpeedle/AMPM/archive/main.tar.gz | tar xz
cd AMPM-main
bin/setup.sh                 # same R2 details + same password; connects to the existing repo
bin/restore.sh --dry-run -v  # optional: preview
bin/restore.sh               # restores the latest snapshot into $HOME
```

Then log out and back in. Run `npm install`, `uv sync` and so on in the projects you use.

- The old username doesn't matter: `/home/<old-user>/…` is restored into the new `$HOME`.
- Don't run `bin/backup.sh` (or turn on timers) on the new machine until after restoring, or `latest` will become a snapshot of an empty home folder.

**Without the scripts:** download restic from <https://github.com/restic/restic/releases>, then:

```bash
export RESTIC_REPOSITORY=s3:https://<ACCOUNT_ID>.r2.cloudflarestorage.com/restic-backups
export AWS_ACCESS_KEY_ID=… AWS_SECRET_ACCESS_KEY=… AWS_DEFAULT_REGION=auto
restic snapshots                                   # prompts for the password
restic restore latest:/home/shpeedle --target ~ --host main
```

That restores your git checkout of this repo too, so the scripts are back after that.

## Everyday commands

`bin/rs` runs restic with the credentials loaded:

```bash
bin/rs snapshots                           # list backups
bin/rs ls latest /home/shpeedle/Documents  # browse
bin/rs restore latest --include /home/shpeedle/Documents/foo.pdf --target /tmp/r  # get one file back
bin/rs stats --mode raw-data               # space used in R2
bin/backup.sh                              # back up now
bin/backup.sh --keep 2                     # back up, then delete all but the newest 2 snapshots
bin/forget.sh                              # list snapshots (all backup names)
bin/forget.sh 1a2b3c4d                     # delete a snapshot and free its space (asks first)
bin/prune.sh                               # drop old snapshots + verify
```

## Several machines

Snapshots are grouped under a **backup name** (`RESTIC_HOST` in `~/.config/restic/env`, default `main`) rather than the hostname. A rebuilt desktop that reuses `main` continues the same history. If two machines should both back up at the same time, give the second one a different name (e.g. `laptop`). Restore it with `RESTIC_HOST=laptop bin/restore.sh`, or pass a snapshot ID.

## Deleting snapshots to save space

Snapshots share data: each one only adds the files that changed since the one before. Deleting an old snapshot frees only the data no remaining snapshot uses (files you've since deleted or changed), so it often frees less than its listed size. `bin/rs stats --mode raw-data` shows what you're actually paying for.

Keeping only 1 snapshot means a file you deleted by mistake is gone after the next backup. `--keep 2` or `--keep 3` costs little and gives you a way back.

## Retention

`bin/prune.sh` (run it manually): it keeps 7 daily, 4 weekly and 12 monthly snapshots per backup name, deletes the rest, then verifies a random 2% of the stored data.
