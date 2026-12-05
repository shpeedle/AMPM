# Contributing to AMPM

Thanks for helping! AMPM is meant to stay small: a few readable bash scripts around restic. Questions are best asked in [Discussions](https://github.com/shpeedle/AMPM/discussions), and everyone taking part follows the [code of conduct](CODE_OF_CONDUCT.md).

## Before you open a pull request

```bash
shellcheck bin/*.sh bin/rs bin/ampm test/*.sh   # lint (config in .shellcheckrc)
python3 -m py_compile bin/secret bin/ampm-cli
test/smoke.sh                          # back up and restore a fake home folder in a temp dir
test/tui.sh                            # drive the bin/ampm dashboard in tmux
test/cli.sh                            # the command line: JSON output, exit codes, --yes
test/container.sh                      # all of the above in a throwaway podman/docker container
nix flake check                        # build the Nix package and run test/cli.sh against it
```

All of them run in CI on every pull request. The tests need restic 0.17+ and python3 (and tmux for `test/tui.sh`). They use a local repository in a temp dir and never touch your real config or storage. `test/container.sh` is the safest way to run them, since nothing runs on your own machine; `test/container.sh bash` gives you a shell there to try things by hand.

To re-record the README's animation after changing the dashboard, run `scripts/demo.sh` (needs podman or docker). It uses a made-up home folder, so nothing from your machine appears in it.

## Guidelines

- **Two front ends, one engine.** The dashboard (`bin/ampm`) and the command line (`bin/ampm-cli`, for scripts and agents) both call the scripts in `bin/`. Put behaviour there, then expose it in both. Command-line changes need `--json` output, no prompts, `--yes` before anything destructive, and an entry in [AGENTS.md](AGENTS.md) if agents should know about it.
- **Never lose data.** Anything that deletes snapshots or overwrites files must ask first, or be an explicit flag the user typed. Make sure a dry run (`--dry-run`) changes nothing.
- **Keep it configurable without forking.** New tunables go in `load_settings` in `bin/lib.sh` with a default, in `config.example` with a comment, and in `S_ROWS` (plus `s_help`) in `bin/ampm` so they show up in Settings. Document them in the README table.
- **Default lists are for everyone.** Additions to `restic/includes.txt` / `restic/excludes.txt` should make sense for most Linux users. Personal paths belong in `~/.config/ampm/`.
- **Stay compatible** with existing `~/.config/restic/env` files and repositories. People restore years-old backups with newer versions of these scripts.
- Keep scripts in plain bash with no extra dependencies beyond restic, coreutils and python3. (`bin/secret` uses the system's libsecret bindings when they're there and falls back to a private file.)
- **Never write secrets to `~/.config/ampm/`**: it's backed up. Secrets go through `bin/secret`. Tests set `AMPM_SECRET_BACKEND=file` so they never touch your real keyring.

## Reporting bugs

Please include your distro, `restic version`, the command you ran, and its output. **Remove** keys, bucket names and account IDs first.
