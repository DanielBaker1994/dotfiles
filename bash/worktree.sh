#!/usr/bin/env bash
# worktree.sh: Twigly worktrees in $WORKTREE_BASE/NAME/<repo> (default ~/jira); prints the folder.
#   worktree.sh                                  (asks name, pick repos with fzf, tab = several)
#   worktree.sh PAY-1234 ~/twigly ~/.config/bansho
#   worktree.sh --hook PAY-1234                  (herdr prefix+n new space; exit 3 = WORKTREE_ON_CREATE off)
# Settings in ~/external/.bashrc: WORKTREE_ON_CREATE=true, WORKTREE_BASE, TWIGLY_SCRIPT. Check: ~/.dotfiles/setup.sh check
set -euo pipefail
if [[ ${1:-} == --hook ]]; then
    hook=1
    shift
    # read settings leniently: an unset var or failing line in ~/external/.bashrc must not kill the hook
    set +eu
    [ -f "$HOME/external/.bashrc" ] && source "$HOME/external/.bashrc" >/dev/null 2>&1
    set -eu
    [[ ${WORKTREE_ON_CREATE:-false} == true ]] || exit 3
fi
base="${WORKTREE_BASE:-$HOME/jira}"
twigly="${TWIGLY_SCRIPT:-/Applications/Twigly.app/Contents/Resources/twigly-wt.sh}"

name=${1:-}
repos=("${@:2}")
[[ -n $name ]] || read -rp "ticket name: " name
[[ -n $name ]] || exit 1
if ((${#repos[@]} == 0)); then
    mapfile -t repos < <(sed -n 's/^path = "\(.*\)"/\1/p' ~/external/twigly.toml |
        fzf --multi --no-height --prompt="repos for $name (tab = several) > ")
fi
((${#repos[@]})) || { [[ ${hook:-0} == 1 ]] && exit 3; exit 1; }  # esc in prefix+n = plain folder

args=()
for r in "${repos[@]}"; do args+=(--root="${r/#\~/$HOME}"); done
"$twigly" create --name="$name" --dest="$base/$name" "${args[@]}" >&2
echo "$base/$name"
