#!/usr/bin/env bash
# Install AMPM for the current user, without sudo:
#
#   curl -fsSL https://github.com/shpeedle/AMPM/releases/latest/download/install.sh | bash
#
# Or download it, read it, then run it:  bash install.sh [options]
#
#   --version 0.2.0   install this release instead of the latest
#   --uninstall       remove AMPM (your settings, secrets and backups are kept)
#   --from DIR        install from release files in DIR instead of downloading (for testing)
#
# What it does: downloads the release archive and its SHA256SUMS from GitHub over HTTPS,
# checks the archive against them, and, when the GitHub CLI (gh) is installed, checks
# GitHub's build attestation too, which proves the archive was built from this repo by its
# release workflow. Then it unpacks AMPM into ~/.local/share/ampm and links
# ~/.local/bin/ampm. Nothing outside those two places is touched.
set -euo pipefail

REPO=shpeedle/AMPM
DEST="${AMPM_INSTALL_DIR:-$HOME/.local/share/ampm}"
LINK_DIR="${AMPM_BIN_DIR:-$HOME/.local/bin}"

say()  { printf '%s\n' "$*"; }
die()  { printf 'error: %s\n' "$*" >&2; exit 1; }
need() { command -v "$1" >/dev/null || die "AMPM needs $1; install it and try again"; }

fetch() { # fetch URL FILE
  if command -v curl >/dev/null; then curl -fsSL --proto '=https' --tlsv1.2 -o "$2" "$1"
  else wget -q --https-only -O "$2" "$1"; fi
}

latest_version() {
  local url
  if command -v curl >/dev/null; then
    url="$(curl -fsSLI --proto '=https' -o /dev/null -w '%{url_effective}' "https://github.com/$REPO/releases/latest")"
  else
    url="$(wget -q --https-only --max-redirect=5 -S -O /dev/null "https://github.com/$REPO/releases/latest" 2>&1 \
           | awk '/^  Location: /{l=$2} END{print l}')"
  fi
  url="${url%$'\r'}"
  [[ "$url" == */tag/v* ]] || die "couldn't find the latest release of $REPO"
  printf '%s' "${url##*/tag/v}"
}

uninstall() {
  if [[ -x "$DEST/bin/ampm" ]] && command -v systemctl >/dev/null \
     && systemctl --user is-enabled restic-backup.timer >/dev/null 2>&1; then
    say "Turning off scheduled backups..."
    "$DEST/bin/setup.sh" --remove-timers >/dev/null || true
  fi
  [[ -L "$LINK_DIR/ampm" ]] && rm -f "$LINK_DIR/ampm"
  rm -rf "$DEST"
  say "✓ Removed AMPM. Your settings (~/.config/ampm), secrets and backups were not touched."
}

main() {
  local version="" from=""
  while (($#)); do
    case "$1" in
      --version)   [[ -n "${2:-}" ]] || die "--version needs a number, like 0.2.0"; version="${2#v}"; shift 2 ;;
      --from)      [[ -d "${2:-}" ]] || die "--from needs a folder"; from="$2"; shift 2 ;;
      --uninstall) uninstall; return ;;
      -h|--help)   sed -n '2,/^[^#]/{/^#/!q;s/^# \{0,1\}//;p}' "$0" 2>/dev/null \
                     || say "See https://github.com/$REPO#install"; return ;;
      *) die "unknown option '$1' (try --help)" ;;
    esac
  done
  [[ "$(uname -s)" == Linux ]] || die "AMPM runs on Linux"
  need bash; need tar; need sha256sum; need python3
  [[ -n "$from" ]] || command -v curl >/dev/null || need wget

  tmp="$(mktemp -d)"   # global: the EXIT trap runs after main returns
  trap 'rm -rf "${tmp:-}"' EXIT

  if [[ -z "$from" ]]; then
    [[ -n "$version" ]] || version="$(latest_version)"
    [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+([.-][0-9A-Za-z.-]+)?$ ]] || die "'$version' isn't a version number"
    say "Downloading AMPM $version..."
    local base="https://github.com/$REPO/releases/download/v$version"
    fetch "$base/ampm-$version.tar.gz" "$tmp/ampm-$version.tar.gz" || die "couldn't download AMPM $version"
    fetch "$base/SHA256SUMS" "$tmp/SHA256SUMS" || die "couldn't download the checksums for AMPM $version"
  else
    local found=("$from"/ampm-*.tar.gz) f
    [[ -f "${found[0]}" ]] || die "no ampm-*.tar.gz in $from"
    f="$(basename "${found[0]}")"
    version="${f#ampm-}"; version="${version%.tar.gz}"
    cp "$from/$f" "$from/SHA256SUMS" "$tmp/" || die "$from needs $f and SHA256SUMS"
  fi

  local archive="ampm-$version.tar.gz"
  (cd "$tmp" && grep -E "  \\*?$archive\$" SHA256SUMS | sha256sum -c --status -) \
    || die "$archive doesn't match its published checksum; nothing was installed"
  say "✓ Checksum matches"
  if [[ -z "$from" ]] && command -v gh >/dev/null && gh auth status >/dev/null 2>&1; then
    gh attestation verify "$tmp/$archive" --repo "$REPO" >/dev/null 2>&1 \
      || die "$archive has no valid build attestation from $REPO; nothing was installed"
    say "✓ Built by $REPO's release workflow (GitHub attestation)"
  fi

  mkdir -p "$tmp/x"
  tar -xzf "$tmp/$archive" -C "$tmp/x" --no-same-owner
  local src="$tmp/x/ampm-$version"
  [[ -x "$src/bin/ampm" ]] || die "$archive doesn't look like an AMPM release"

  # Swap the new version in, so a failed install leaves the old one working.
  mkdir -p "$(dirname "$DEST")" "$LINK_DIR"
  rm -rf "$DEST.new" "$DEST.old"
  cp -R "$src" "$DEST.new"
  [[ -e "$DEST" ]] && mv "$DEST" "$DEST.old"
  mv "$DEST.new" "$DEST"
  rm -rf "$DEST.old"
  ln -sfn "$DEST/bin/ampm" "$LINK_DIR/ampm"
  say "✓ Installed AMPM $version in $DEST"

  case ":$PATH:" in
    *":$LINK_DIR:"*) ;;
    *) say "" ; say "Add $LINK_DIR to your PATH to run ampm from anywhere, e.g.:"
       say "  echo 'export PATH=\"$LINK_DIR:\$PATH\"' >> ~/.bashrc" ;;
  esac
  say ""
  if [[ -d "$HOME/.config/ampm/storage" || -f "$HOME/.config/restic/env" ]]; then
    say "Your existing settings and storages are used as before. Run: ampm"
  else
    say "Next: run 'ampm' and pick Set up AMPM (or run $DEST/bin/setup.sh)."
  fi
}

main "$@"
