#!/usr/bin/env bash
# git.sh: open lazygit (prefix+g) or git push (palette "! Git Push") for the focused pane's repo.
# Multi-repo worktree folders (e.g. ~/jira/<ticket> with sibling repos) pick a repo via fzf first.
# Usage: git.sh [ui|push] [DIR]
set -uo pipefail
export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"

mode="${1:-ui}"
dir="${2:-$PWD}"
case $mode in ui|push) ;; *) echo "usage: git.sh [ui|push] [DIR]" >&2; exit 2 ;; esac
cd "$dir" 2>/dev/null || { echo "no such folder: $dir (any key closes)"; read -rsn1; exit 1; }
dir=$PWD

# repos: sibling repos next to the repo DIR is in (current first), else repos directly in DIR; several -> fzf
cur=$(git rev-parse --show-toplevel 2>/dev/null || true)
root=$dir
[ -n "$cur" ] && root=${cur%/*}
list=${cur:+$cur$'\n'}
# never scan $HOME itself (a repo directly in $HOME like .dotfiles stands alone; $HOME has no repo)
if [ "$root" != "$(cd "$HOME" && pwd -P)" ]; then
    shopt -s nullglob dotglob
    for g in "$root"/*/.git; do
        [ -e "$g" ] && [ "${g%/.git}" != "$cur" ] && list="$list${g%/.git}"$'\n'
    done
    shopt -u nullglob dotglob
fi
list="${list%$'\n'}"
n=0; [ -n "$list" ] && n=$(printf '%s\n' "$list" | wc -l | tr -d ' ')
if [ "$n" = 0 ]; then
    echo "no git repo in $dir (any key closes)"; read -rsn1; exit 1
elif [ "$n" = 1 ]; then
    repo=$list
else
    rows=$(while IFS= read -r r; do
        printf '%s\t%s  (%s)\n' "$r" "${r##*/}" "$(git -C "$r" branch --show-current 2>/dev/null)"
    done <<<"$list")
    repo=$(printf '%s\n' "$rows" | FZF_DEFAULT_OPTS= FZF_DEFAULT_OPTS_FILE=/dev/null fzf --delimiter=$'\t' --with-nth=2 --layout=reverse --prompt="repo> " | cut -f1)
    [ -n "$repo" ] || exit 0
fi
cd "$repo" || exit 1

if [ "$mode" = push ]; then
    branch=$(git branch --show-current)
    if [ -z "$branch" ]; then echo "detached HEAD in $repo (any key closes)"; read -rsn1; exit 1; fi
    printf '\033[1m%s\033[0m  %s\n\n$ git push -u origin %s\n' "${repo##*/}" "$repo" "$branch"
    git push -u origin "$branch"; rc=$?
    if [ "$rc" != 0 ]; then
        echo
        if git fetch -q origin "$branch" 2>/dev/null; then
            lost=$(git log --oneline --format='  %h %s (%cr, %an)' HEAD..FETCH_HEAD)
            [ -n "$lost" ] && printf 'On origin/%s only (forcing deletes these):\n%s\n\n' "$branch" "$lost"
        fi
        read -r -p "push failed. git push --force-with-lease -u origin $branch ? [y/N] " yes
        case $yes in
            y|Y) printf '$ git push --force-with-lease -u origin %s\n' "$branch"; git push --force-with-lease -u origin "$branch"; rc=$? ;;
        esac
    fi
    printf '\n%s (any key closes)' "$([ "$rc" = 0 ] && echo pushed || echo 'not pushed')"
    read -rsn1; exit "$rc"
fi

exec lazygit
