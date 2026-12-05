#!/usr/bin/env bash
# Inside the recording container: a made-up home folder with a few weeks of backups.
set -euo pipefail
export HOME=/home/alex USER=alex AMPM_SECRET_BACKEND=file
mkdir -p "$HOME"/{Documents/taxes,Pictures/2026,repos/website/src,.ssh,.config/app}
for i in $(seq 1 40); do head -c $((RANDOM * 20)) /dev/urandom > "$HOME/Pictures/2026/IMG_$((1000 + i)).jpg"; done
for i in $(seq 1 12); do head -c $((RANDOM * 3)) /dev/urandom > "$HOME/repos/website/src/page$i.html"; done
echo "notes" > "$HOME/Documents/notes.md"; echo "2025 return" > "$HOME/Documents/taxes/2025.pdf"
echo "key" > "$HOME/.ssh/id_ed25519"; echo "theme=dark" > "$HOME/.config/app/settings"
echo demo-password | /ampm/bin/ampm storage add usb --type local --path /srv/backups --password-stdin --init >/dev/null
# Backups spread over the last three weeks.
for d in 21 14 7 3 1; do
  echo "change $d" >> "$HOME/Documents/notes.md"
  AMPM_STORAGE=usb /ampm/bin/backup.sh --quiet --time "$(date -d "-$d days 09:30" '+%Y-%m-%d %H:%M:%S')" >/dev/null
done
