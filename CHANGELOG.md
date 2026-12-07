# Changelog

All notable changes to AMPM. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow [Semantic Versioning](https://semver.org/).

## [Unreleased]

### Added

- Keep secrets in your own vault instead of AMPM's keyring. Each storage can get its repository password from a command (`--password-command`, or "Password from" in Storage), such as `op read`, `pass show`, `vault kv get` or `aws secretsmanager get-secret-value`. It can also get its S3 keys from an AWS CLI profile, SSO included (`--aws-profile`), or from a command (`--keys-command`). Nothing is saved; the commands run each time AMPM connects.
- New exit code 13, `credentials_unavailable`, when that command fails, such as a locked vault or an expired SSO login. The error comes with a hint on what to run, and scheduled backups and clean-ups show a desktop notification.
- `storage list --json` shows where each storage's secrets come from (`secret_sources`).

### Fixed

- The dashboard reads a storage's secrets once when it loads, not twice.

## [0.1.0] - 2026-12-05

The first release.

### Added

- Back up your home folder with restic, with sensible default include and exclude lists you can tailor.
- Restore onto a new machine, even under a different username.
- Several storages: Cloudflare R2, any S3-compatible service, a folder, or any restic repository. Secrets are kept in your system keyring.
- `bin/ampm`, a full-screen terminal dashboard.
- A command line for scripts and AI agents: `ampm COMMAND --json`, with no prompts, `--yes` before anything destructive, and documented exit codes. See [AGENTS.md](AGENTS.md).
- Retention as one choice: keep snapshots for 1 week, 1 month, 6 months, 1 year or any number of days.
- Scheduled backups and clean-ups with systemd timers.
- `ampm verify` and **Check my backups**: a restore drill that checks the repository, restores random files into a temporary folder and verifies them, without touching your home folder.
- A code of conduct, issue forms for bugs and feature requests, and Discussions for questions.
- A Nix flake: `nix run github:shpeedle/AMPM`, a package with every dependency (restic, Python, the keyring bindings), and an overlay. `nix flake check` runs the command-line tests against it.
- `install.sh`: installs a checksum-verified (and, with `gh`, attestation-verified) release into `~/.local/share/ampm`, without sudo.

[Unreleased]: https://github.com/shpeedle/AMPM/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/shpeedle/AMPM/releases/tag/v0.1.0
