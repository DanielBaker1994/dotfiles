#!/usr/bin/env bash
# Twigly worktrees + zoxide. Sourced: defines worktree_create (`worktree` in .bashrc). Run: herdr prefix+n hook.
#
#   worktree PAY-1234 bansho twigly        (shell)
#   new space › PAY-1234 bansho twigly     (herdr prefix+n, needs WORKTREE_ON_CREATE=true)
#
#   ~/jira/PAY-1234/
#   ├── bansho/    worktree of ~/.config/bansho, branch PAY-1234
#   └── twigly/    worktree of ~/twigly,         branch PAY-1234
#
# No repos = the current repo. Override paths/flag in ~/external/.bashrc.
WORKTREE_BASE_DIR="${WORKTREE_BASE_DIR:-$HOME/jira}"
TWIGLY_SCRIPT="${TWIGLY_SCRIPT:-/Applications/Twigly.app/Contents/Resources/twigly-wt.sh}"

worktree_create() {
    local name=$1 dest r args=()
    [[ -n $name ]] || { echo "usage: worktree_create NAME [REPO...]" >&2; return 1; }
    [[ -x $TWIGLY_SCRIPT ]] || { echo "worktree_create: no Twigly script at $TWIGLY_SCRIPT (set TWIGLY_SCRIPT)" >&2; return 1; }
    shift
    dest="$WORKTREE_BASE_DIR/$name"
    for r in "${@:-.}"; do
        [[ -d $r ]] || r=$(zoxide query "$r") || return 1
        r=$(git -C "$r" rev-parse --show-toplevel) || return 1
        # branch only on origin: make it local so Twigly checks it out instead of branching off main
        git -C "$r" show-ref -q --verify "refs/heads/$name" ||
            { git -C "$r" fetch -q origin "$name" 2>/dev/null && git -C "$r" branch -q --track "$name" "origin/$name"; }
        args+=(--root="$r")
    done
    "$TWIGLY_SCRIPT" create --name="$name" --dest="$dest" "${args[@]}" || return
    cd "$dest" || return
}

# run by herdr prefix+n: exit 3 when off (prefix+n then makes a plain folder), else print the new folder
if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
    [ -f "$HOME/external/.bashrc" ] && source "$HOME/external/.bashrc" >/dev/null 2>&1
    [[ ${WORKTREE_ON_CREATE:-false} == true ]] || exit 3
    read -ra words <<<"$1"
    cwd=$(herdr pane list | jq -r '.result.panes[] | select(.focused) | .foreground_cwd // .cwd' | head -n1)
    cd "${cwd:-$HOME}" || exit 1
    worktree_create "${words[@]}" >&2 && pwd
fi
