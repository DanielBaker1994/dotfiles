#!/usr/bin/env bash
# hunk.sh: review a repo with hunk inside Rex (prefix+g diff, prefix+G log; nvim <leader>gh / <leader>gH).
# Usage: hunk.sh diff|log [DIR] [REX_CLIENT_ID]   (diff = merge-base with the default branch .. working tree, like a PR's Files changed)
set -uo pipefail
REX_DIR="$HOME/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS"
export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH:$REX_DIR"
mode="${1:-diff}" dir="${2:-$PWD}" client="${3:-}"
case $mode in diff|log) ;; *) echo "usage: hunk.sh diff|log [DIR] [REX_CLIENT_ID]" >&2; exit 2 ;; esac
cd "$dir" 2>/dev/null || { echo "no such folder: $dir"; read -rsn1; exit 1; }
dir=$PWD

# repo: DIR itself if inside one, else the repos below it (.git dir or file, two levels)
repo=$(git rev-parse --show-toplevel 2>/dev/null)
if [ -z "$repo" ]; then
    list=""
    for g in "$dir"/*/.git "$dir"/*/*/.git; do
        [ -e "$g" ] && list="$list${g%/.git}"$'\n'
    done
    list="${list%$'\n'}"
    n=0; [ -n "$list" ] && n=$(printf '%s\n' "$list" | wc -l | tr -d ' ')
    if [ "$n" = 0 ]; then echo "no git repo in $dir (any key closes)"; read -rsn1; exit 1
    elif [ "$n" = 1 ]; then repo=$list
    else
        rows=$(while IFS= read -r r; do
            printf '%s\t%s  (%s)\n' "$r" "${r#"$dir"/}" "$(git -C "$r" branch --show-current 2>/dev/null)"
        done <<<"$list")
        repo=$(printf '%s\n' "$rows" | fzf --delimiter=$'\t' --with-nth=2 --prompt="repo> " | cut -f1)
        [ -n "$repo" ] || exit 0
    fi
fi
cd "$repo" || exit 1

# hide Rex's tab sidebar while open (only if it is showing); toggle back on exit
if command -v rex >/dev/null; then
    [ -n "$client" ] || client=$(rex client list --json 2>/dev/null | jq -r '.clients[] | select(.info.kind=="app") | .client_id' 2>/dev/null | head -n1)
    if [ -n "$client" ] && [ "$(defaults read com.superlogical.rex Workspace.sidebarCollapsed 2>/dev/null)" = 0 ]; then
        rex -C "$client" do client.sidebar.toggle >/dev/null 2>&1
        trap 'rex -C "$client" do client.sidebar.toggle >/dev/null 2>&1' EXIT
        trap 'exit 129' HUP; trap 'exit 130' INT; trap 'exit 143' TERM
    fi
fi

if [ "$mode" = log ]; then hunk log; exit; fi
base=""
ref=$(git symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null)
for b in $ref origin/main origin/master main master; do
    git rev-parse -q --verify "$b^{commit}" >/dev/null 2>&1 && base=$(git merge-base HEAD "$b" 2>/dev/null) && [ -n "$base" ] && break
    base=""
done
if [ -n "$base" ]; then hunk diff "$base"; else hunk diff; fi
