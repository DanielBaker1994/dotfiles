#!/usr/bin/env bash
# Daily Ghostty background rotation. Picks images/japan/* by Eastern-time day
# number (days since epoch mod count), points images/current.jpg at it and, if
# that changed, tells running Ghostty to reload. Idempotent and ~50 ms; run
# automatically from bash/.bash_profile, so there is nothing to install.
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
shopt -s nullglob
imgs=("$DIR"/images/japan/*.jpg)
n=${#imgs[@]}
[ "$n" -gt 0 ] || { echo "no images" >&2; exit 1; }

# Calendar date in New York -> day number (computed in UTC so DST can't skew it).
et_date=$(TZ=America/New_York date +%Y-%m-%d)
days=$(( $(TZ=UTC date -j -f %Y-%m-%d "$et_date" +%s) / 86400 ))
pick="${imgs[$(( days % n ))]}"

link="$DIR/images/current.jpg"
[ "$(readlink "$link" 2>/dev/null)" = "japan/$(basename "$pick")" ] && exit 0
ln -sfn "japan/$(basename "$pick")" "$link"
echo "$et_date -> $(basename "$pick")"
# the Rex popups' blurred copy, made now so the first popup doesn't wait for it
"$DIR/../rex/popup-bg.sh" --bake </dev/null >/dev/null 2>&1 &
# Ghostty reloads its config on SIGUSR2 (re-reads the background image).
pkill -USR2 -x ghostty 2>/dev/null || true
