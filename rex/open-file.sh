#!/bin/bash
# open-file.sh: files as nvim tabs in the Rex session "open files" (made when missing), that session and tab shown, Rex to the front.
#   rex/open-file.sh FILE...      ~/Applications/Nvim.app (built by setup.sh, item openers) runs this on a double-click
#   OPEN_SESSION=NAME rex/open-file.sh FILE   another session
set -uo pipefail
export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin:$HOME/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS"
log="$HOME/Library/Logs/dotfiles/open-file.log"; mkdir -p "${log%/*}"
say() { printf '%s INFO open-file: %s\n' "$(date +%FT%T)" "$*" >>"$log"; }
nvim=$(command -v nvim) || { say "nvim not found"; exit 1; }
name=${OPEN_SESSION:-open files}
pgrep -xq Rex || open -a Rex
for _ in {1..40}; do   # a Rex that is just starting needs a moment before it can be told what to show
    client=$(rex client ls --json 2>/dev/null | jq -r '[.clients[] | select(.info.kind == "app")][0].client_id // empty'); [ -n "$client" ] && break; sleep 0.25
done
sid=$(rex ls --json | jq -r --arg n "$name" '[.sessions[] | select(.label == $n)][0].session_id // empty')
win=''
for f in "$@"; do
    # no such session yet: its first tab is this file, so there is never an empty shell tab
    if [ -n "$sid" ]; then out=$(rex window new -s "$sid" -c "$(dirname "$f")" --json "$(basename "$f")" -- "$nvim" "$f" 2>>"$log")
    else out=$(rex new "$name" -c "$(dirname "$f")" --window "$(basename "$f")" --json -- "$nvim" "$f" 2>>"$log"); fi || { say "failed: $f"; continue; }
    sid=$(jq -r --arg s "$sid" '.session_id // $s' <<<"$out"); win=$(jq -r '.window_id // empty' <<<"$out")
    say "$f in '$name' $sid $win"
done
[ -n "$sid" ] || exit 1
rex ${client:+-C "$client"} do session.select session_id="$sid" ${win:+window_id="$win"} >/dev/null 2>>"$log" || say "could not show '$name'"
open -a Rex
