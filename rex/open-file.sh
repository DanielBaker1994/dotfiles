#!/bin/bash
# open-file.sh: files as nvim tabs in the Rex session you used last (a new session "files" when there is none), Rex to the front.
#   rex/open-file.sh FILE...      ~/Applications/Nvim.app (built by setup.sh, item openers) runs this on a double-click
set -uo pipefail
export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin:$HOME/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS"
log="$HOME/Library/Logs/dotfiles/open-file.log"; mkdir -p "${log%/*}"
say() { printf '%s INFO open-file: %s\n' "$(date +%FT%T)" "$*" >>"$log"; }
nvim=$(command -v nvim) || { say "nvim not found"; exit 1; }
pgrep -xq Rex || { open -a Rex; sleep 2; }
live=$(rex ls --json | jq -r '.sessions[].session_id')
sid=${OPEN_SESSION:-}   # tests set it
[ -n "$sid" ] || while IFS=$'\t' read -r id _; do
    grep -qxF -- "$id" <<<"$live" && { sid=$id; break; }
done < <(cat "$HOME/Library/Caches/dotfiles/session-visits.txt" 2>/dev/null)
[ -n "$sid" ] || sid=$(rex new files -c "$HOME" --json | jq -r .session_id)
for f in "$@"; do
    rex window new -s "$sid" -c "$(dirname "$f")" "$(basename "$f")" -- "$nvim" "$f" >/dev/null 2>>"$log" && say "$f in $sid" || say "failed: $f"
done
[ -z "${OPEN_SESSION:-}" ] || exit 0
client=$(rex client list --json | jq -r '[.clients[] | select(.info.kind == "app")][0].client_id // empty')
rex ${client:+-C "$client"} do session.select session_id="$sid" >/dev/null 2>>"$log"
open -a Rex
