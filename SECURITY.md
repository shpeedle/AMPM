# Security

AMPM handles your backups, the password that encrypts them, and the keys to your storage, so security reports are very welcome.

## Reporting a problem

Please report it privately: open the repo's **Security** tab and choose **Report a vulnerability**. Don't open a public issue. You'll get a reply within a week. Once a fix is released, you'll be credited in the release notes, unless you'd rather not be.

Please include what an attacker could do, the steps to reproduce it, and the AMPM version (`ampm --version`).

## What's in scope

- Secrets ending up somewhere they shouldn't be: in files that get backed up, in logs, on the command line, in JSON output, or readable by other users.
- The installer accepting an archive that doesn't match the published release.
- AMPM deleting or overwriting data without the confirmation or `--yes` it promises.
- Shell injection through settings, storage details, file names or snapshot contents.

Problems in restic itself belong with [restic](https://github.com/restic/restic/security).

## Supported versions

Only the latest release gets security fixes.

## How AMPM protects your data

- Backups are encrypted by restic on your machine before upload. Without the repository password, nobody can read them, including your storage provider and us.
- Passwords and access keys live in your system keyring, or in a file only you can read (`~/.config/restic/`), which is never backed up. They go to restic in its environment, never on a command line.
- Releases are built by GitHub Actions from a tagged commit, with SHA256 checksums and a signed build attestation. `install.sh` checks both before installing anything.
