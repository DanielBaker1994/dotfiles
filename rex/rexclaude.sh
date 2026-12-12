#!/usr/bin/env bash
# rexclaude: a Rex session for a Claude Code conversation: its folder, named "<repo> · <title>", `claude --resume ID` typed (not run).
#   rexclaude 50a15484-af00-4140-9c29-fd47bb2f20c7          (enter in that session starts it; --run starts it now)
set -euo pipefail
id=${1:?usage: rexclaude CONVERSATION_ID [--run]}
REX_DIR="$HOME/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS"
export PATH="$PATH:$REX_DIR"
f=$(ls "$HOME"/.claude/projects/*/"$id".jsonl 2>/dev/null | head -1)
[ -n "$f" ] || { echo "rexclaude: no conversation $id in ~/.claude/projects" >&2; exit 1; }
# the folder it ran in most (claude --resume only finds it from there), and its last title
cwd=$(jq -r 'select(.cwd) | .cwd' "$f" | sort | uniq -c | sort -rn | awk 'NR==1{$1=""; sub(/^ /,""); print}')
title=$(jq -r 'select(.type=="custom-title" or .type=="ai-title" or .type=="summary") | (.customTitle // .aiTitle // .summary)' "$f" | tail -1)
name="${cwd##*/}${title:+ · $title}"
[ -d "$cwd" ] || { echo "rexclaude: folder $cwd is gone" >&2; exit 1; }
made=$(rex new "$name" -c "$cwd" --window "$name" --json)
s=$(jq -r .session_id <<<"$made") b=$(jq -r '.initial_windows[0].block_ids[0]' <<<"$made")
sleep 1   # let the shell draw its prompt before typing
rex send -s "$s" -b "$b" "claude --resume $id"
[ "${2:-}" = --run ] && rex send-key -s "$s" -b "$b" enter
echo "$name: $cwd, typed: claude --resume $id${2:+ (started)}"
