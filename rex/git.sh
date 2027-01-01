#!/usr/bin/env bash
# git.sh: open lazygit (prefix+g) or git push (palette "! Git Push") for the focused pane's repo.
# Multi-repo worktree folders (e.g. ~/jira/<ticket> with sibling repos) pick a repo via fzf first.
# diff / jira / pr are lazygit's ; menu: whole branch vs main, the branch's Jira ticket, gh pr create.
# Usage: git.sh [ui|push|diff|jira|pr] [DIR]   (DRY=1 git.sh jira: print the URL only)
set -uo pipefail
export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"

mode="${1:-ui}"
dir="${2:-$PWD}"
case $mode in ui|push|diff|jira|pr) ;; *) echo "usage: git.sh [ui|push|diff|jira|pr] [DIR]" >&2; exit 2 ;; esac
cd "$dir" 2>/dev/null || { echo "no such folder: $dir (any key closes)"; read -rsn1; exit 1; }
dir=$PWD

# repos: if DIR is inside a git repo, open it directly; otherwise scan direct child repos (e.g. ~/jira/<ticket>)
cur=$(git rev-parse --show-toplevel 2>/dev/null || true)
if [ -n "$cur" ]; then
    repo=$cur
else
    list=""
    # never scan $HOME itself
    if [ "$dir" != "$(cd "$HOME" && pwd -P)" ]; then
        shopt -s nullglob dotglob
        for g in "$dir"/*/.git; do
            [ -e "$g" ] && list="$list${g%/.git}"$'\n'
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
        git_branch() {
            local g="$1/.git" head
            if [ -f "$g" ]; then
                IFS= read -r head <"$g"
                g=${head#gitdir: }
                [[ $g == /* ]] || g="$1/$g"
            fi
            [ -r "$g/HEAD" ] || return 0
            IFS= read -r head <"$g/HEAD"
            if [[ $head == ref:\ refs/heads/* ]]; then
                printf '%s' "${head#ref: refs/heads/}"
            else
                printf '%.7s' "$head"
            fi
        }
        rows=$(while IFS= read -r r; do
            printf '%s\t%s  (%s)\n' "$r" "${r##*/}" "$(git_branch "$r")"
        done <<<"$list")
        repo=$(printf '%s\n' "$rows" | FZF_DEFAULT_OPTS= FZF_DEFAULT_OPTS_FILE=/dev/null fzf \
            --delimiter=$'\t' --with-nth=2 --layout=reverse --prompt="repo> " \
            --header='⏎ open · ^n/^p or ^j/^k move · esc close' \
            --bind 'ctrl-n:down,ctrl-p:up,ctrl-j:down,ctrl-k:up' | cut -f1)
        [ -n "$repo" ] || exit 0
    fi
fi
cd "$repo" || exit 1

if [ "$mode" = jira ]; then # errors on stderr: lazygit shows them in a box
    branch=$(git branch --show-current)
    [[ $branch =~ (^|/)([A-Z][A-Z0-9]+-[0-9]+) ]] || { echo "No Jira ticket in the branch name: ${branch:-detached HEAD}" >&2; exit 1; }
    ticket=${BASH_REMATCH[2]}
    base=$(bash -c '. "$1" >/dev/null 2>&1; printf %s "${JIRA_URL:-}"' sh "$HOME/.dotfiles/bash/external.sh")
    [ -n "$base" ] || { echo "JIRA_URL is not set in ~/.dotfiles/bash/external.sh" >&2; exit 1; }
    url="${base%/}/browse/$ticket"
    [ -z "${DRY:-}" ] || { echo "$url"; exit 0; }
    exec open "$url"
fi

if [ "$mode" = diff ]; then
    base=$(git symbolic-ref -q --short refs/remotes/origin/HEAD || true)
    for b in origin/main origin/master main master; do
        [ -n "$base" ] && break
        git rev-parse -q --verify "$b" >/dev/null && base=$b
    done
    if [ -z "$base" ]; then echo "no main branch in $repo (any key closes)"; read -rsn1; exit 1; fi
    if git diff --quiet "$base...HEAD"; then echo "nothing committed on this branch beyond $base (any key closes)"; read -rsn1; exit 0; fi
    git diff "$base...HEAD" | delta --features=glass --side-by-side --paging=always --pager 'less -Rc'
    exit 0
fi

if [ "$mode" = pr ]; then
    printf '$ gh pr create\n'; gh pr create
    printf '\n(any key closes)'; read -rsn1; exit 0 # 0: else lazygit asks for a key too
fi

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

if [ -n "${REX_LAZYGIT_CFG:-}" ]; then
    exec lazygit -ucf "$REX_LAZYGIT_CFG"
fi
exec lazygit
