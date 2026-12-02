#!/usr/bin/env bash
# worktree.sh: Twigly worktrees in ~/jira/NAME/<repo>, asks for anything missing; prints the folder.
#   worktree.sh                                       (asks name, pick repos with fzf, tab = several)
#   worktree.sh PAY-1234 ~/twigly ~/.config/bansho
# Override: WORKTREE_BASE (default ~/jira), TWIGLY_SCRIPT (default inside /Applications/Twigly.app)
set -euo pipefail
base="${WORKTREE_BASE:-$HOME/jira}"
twigly="${TWIGLY_SCRIPT:-/Applications/Twigly.app/Contents/Resources/twigly-wt.sh}"

name=${1:-}
repos=("${@:2}")
[[ -n $name ]] || read -rp "ticket name: " name
[[ -n $name ]] || exit 1
if ((${#repos[@]} == 0)); then
    mapfile -t repos < <(sed -n 's/^path = "\(.*\)"/\1/p' ~/external/twigly.toml |
        fzf --multi --prompt="repos for $name (tab = several) > ")
fi
((${#repos[@]})) || exit 1

args=()
for r in "${repos[@]}"; do args+=(--root="${r/#\~/$HOME}"); done
"$twigly" create --name="$name" --dest="$base/$name" "${args[@]}" >&2
echo "$base/$name"
