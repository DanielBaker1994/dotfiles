#!/usr/bin/env bash
# claude-status.sh: Claude Code statusLine: "82k tokens · Opus 5.5 · medium"; in Rex the tab also gets "(82k opus med)" (sidebar).
#   ~/.claude/settings.json: "statusLine": {"type": "command", "command": "$HOME/.dotfiles/rex/claude-status.sh"}   (setup.sh sets it)
# The tab text is saved in ~/Library/Caches/dotfiles/claude-tokens/<block>; rex/tabs.lua keeps it on through renumbering.
set -uo pipefail
REX_DIR="$HOME/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS"
export PATH="$PATH:$REX_DIR:/opt/homebrew/bin:/usr/local/bin"
in=$(cat)
# tokens in context only (from the latest API response)
tok=$(jq -r '(.context_window.total_input_tokens // 0) + (.context_window.total_output_tokens // 0)' <<<"$in" 2>/dev/null) || tok=0
k=$(awk -v t="${tok:-0}" 'BEGIN { printf (t >= 1000 ? "%.0fk" : "%d"), (t >= 1000 ? t / 1000 : t) }')
# effort level (low medium high xhigh max), "medium" shortened to "med" on the tab
eff=$(jq -r '.effort.level // empty' <<<"$in" 2>/dev/null)
# model: line shows .model.display_name ("Opus 5.5"); tab shows the family word only ("opus"); falls back to .model.id
mname=$(jq -r '.model.display_name // empty' <<<"$in" 2>/dev/null)
mid=$(jq -r '.model.id // empty' <<<"$in" 2>/dev/null)
fam=$(tr 'A-Z' 'a-z' <<<"${mname:-$mid}" | tr -c 'a-z\n' ' ' | tr -s ' ' '\n' | grep -vx -e '' -e claude -e anthropic -e us -e eu | head -1)
[ -n "$mname" ] || mname=${fam:-}
printf '%s tokens%s%s\n' "$k" "${mname:+ · $mname}" "${eff:+ · $eff}"
want="$k${fam:+ $fam}${eff:+ ${eff/medium/med}}"   # tokens model effort; a missing piece is left out

[ -n "${REX_BLOCK:-}" ] || exit 0
dir="$HOME/Library/Caches/dotfiles/claude-tokens"; mkdir -p "$dir"
[ "$(cat "$dir/$REX_BLOCK" 2>/dev/null)" = "$want" ] && exit 0   # unchanged: no rex calls
printf '%s' "$want" >"$dir/$REX_BLOCK"
# relabel the tab now (tabs.lua does the same on its own events): "N name (82k opus med)"
w=$(rex block inspect "$REX_BLOCK" --json 2>/dev/null | jq -r '.block.window_id // empty')
[ -n "$w" ] || exit 0
label=$(rex window ls --json 2>/dev/null | jq -r --arg w "$w" '.. | objects | select(.window_id? == $w) | .label' | head -1)
base=$(sed -E 's/ ◆ .*$//; s/( \([0-9]+k?( [a-z]+)*\))+$//' <<<"$label")
rex window rename "$w" "$base ($want)" >/dev/null 2>&1 &
