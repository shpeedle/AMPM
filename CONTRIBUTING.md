# Contributing to AMPM

Thanks for helping! AMPM is meant to stay small: a few readable bash scripts around restic.

## Before you open a pull request

```bash
shellcheck bin/*.sh bin/rs bin/ampm test/*.sh   # lint (config in .shellcheckrc)
test/smoke.sh                          # back up and restore a fake home folder in a temp dir
```

Both run in CI on every pull request. The smoke test needs restic 0.17+ and python3. It uses a local repository in a temp dir and never touches your real config or storage.

## Guidelines

- **Never lose data.** Anything that deletes snapshots or overwrites files must ask first, or be an explicit flag the user typed. Make sure a dry run (`--dry-run`) changes nothing.
- **Keep it configurable without forking.** New tunables go in `load_settings` in `bin/lib.sh` with a default, and in `config.example` with a comment. Document them in the README table.
- **Default lists are for everyone.** Additions to `restic/includes.txt` / `restic/excludes.txt` should make sense for most Linux users. Personal paths belong in `~/.config/ampm/`.
- **Stay compatible** with existing `~/.config/restic/env` files and repositories. People restore years-old backups with newer versions of these scripts.
- Keep scripts in plain bash with no extra dependencies beyond restic, coreutils and python3.

## Reporting bugs

Please include your distro, `restic version`, the command you ran, and its output. **Remove** keys, bucket names and account IDs first.
