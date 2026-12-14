#!/usr/bin/env bash
# hunk.sh: review a repo with hunk inside Rex (prefix+g log, prefix+G unstaged + staged + commits, palette "! Git Push"; `hunk.sh branches` for a dedicated remote-branch session; nvim <leader>gh / <leader>gH).
# Usage: hunk.sh log|diff|push|branches [DIR] [REX_CLIENT_ID]
set -uo pipefail
REX_DIR="$HOME/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS"
export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH:$REX_DIR"
self="${BASH_SOURCE[0]}"
mode="${1:-diff}"

# Internal preview helper for `branches` mode: hunk.sh --preview BASE REF
if [ "$mode" = "--preview" ]; then
    base="${2:-}" ref="${3:-}"
    [ -n "$base" ] && [ -n "$ref" ] || exit 0
    mb=$(git merge-base "$base" "$ref" 2>/dev/null)
    counts=$(git rev-list --left-right --count "$base...$ref" 2>/dev/null || echo "0 0")
    behind=$(awk '{print $1}' <<<"$counts") ahead=$(awk '{print $2}' <<<"$counts")
    printf '\033[1m%s\033[0m  \033[2m(%s...%s)\033[0m  \033[32m+%s\033[0m \033[31m-%s\033[0m\n\n' \
        "${ref#*/}" "$base" "$ref" "$ahead" "$behind"
    if [ "$ahead" = 0 ]; then
        printf '\033[2mNo commits ahead of %s.\033[0m\n' "$base"
    else
        git log --color=always --format='%C(yellow)%h%C(reset) %s %C(dim)(%cr, %an)%C(reset)' -n 15 "$base..$ref" 2>/dev/null
        echo
        if [ -n "$mb" ]; then
            git diff --color=always --stat "$mb" "$ref" 2>/dev/null
        else
            git diff --color=always --stat "$base" "$ref" 2>/dev/null
        fi
    fi
    exit 0
fi

dir="${2:-$PWD}" client="${3:-}"
case $mode in diff|log|push|branches) ;; *) echo "usage: hunk.sh diff|log|push|branches [DIR] [REX_CLIENT_ID]" >&2; exit 2 ;; esac
cd "$dir" 2>/dev/null || { echo "no such folder: $dir"; read -rsn1; exit 1; }
dir=$PWD

# repos: the ones beside the repo DIR is in (current one first), else the ones directly in DIR; several -> fzf
# In `branches` mode when DIR is already inside a git repo, stay pinned to that repo (dedicated session).
cur=$(git rev-parse --show-toplevel 2>/dev/null)
if [ "$mode" = branches ] && [ -n "$cur" ]; then
    repo=$cur
else
    root=$dir
    [ -n "$cur" ] && root=${cur%/*}
    list=${cur:+$cur$'\n'}
    # a repo sitting directly in $HOME (.dotfiles) stands alone
    if [ -z "$cur" ] || [ "$root" != "$(cd "$HOME" && pwd -P)" ]; then
        for g in "$root"/*/.git; do
            [ -e "$g" ] && [ "${g%/.git}" != "$cur" ] && list="$list${g%/.git}"$'\n'
        done
    fi
    list="${list%$'\n'}"
    n=0; [ -n "$list" ] && n=$(printf '%s\n' "$list" | wc -l | tr -d ' ')
    if [ "$n" = 0 ]; then echo "no git repo in $dir (any key closes)"; read -rsn1; exit 1
    elif [ "$n" = 1 ]; then repo=$list
    else
        rows=$(while IFS= read -r r; do
            printf '%s\t%s  (%s)\n' "$r" "${r##*/}" "$(git -C "$r" branch --show-current 2>/dev/null)"
        done <<<"$list")
        repo=$(printf '%s\n' "$rows" | fzf --delimiter=$'\t' --with-nth=2 --layout=reverse --prompt="repo> " | cut -f1)
        [ -n "$repo" ] || exit 0
    fi
fi
cd "$repo" || exit 1

default_ref() {
    local r b
    r=$(git symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null)
    for b in $r origin/main origin/master main master; do
        git rev-parse -q --verify "$b^{commit}" >/dev/null 2>&1 && { echo "$b"; return 0; }
    done
    return 1
}

# branches: GitHub-style remote branch browser (B - A in hunk without checking out)
if [ "$mode" = branches ]; then
    remote="origin"
    git remote get-url "$remote" >/dev/null 2>&1 || remote=$(git remote 2>/dev/null | head -n1)
    if [ -z "$remote" ]; then
        echo "no git remote in $repo (any key closes)"; read -rsn1; exit 1
    fi
    base=$(default_ref || true)
    [ -n "$base" ] || base=$(git for-each-ref --sort=-committerdate --format='%(refname:short)' "refs/remotes/$remote" | grep -v "^$remote/HEAD$" | head -n1)
    [ -n "$base" ] || { echo "no remote branches found; run git fetch (any key closes)"; read -rsn1; exit 1; }

    G=$'\033[32m' D=$'\033[2m' N=$'\033[0m'
    list_refs() {
        local skip_base=${1:-1}
        git for-each-ref --sort=-committerdate \
            --format=$'%(refname:short)\t%(committerdate:relative)\t%(authorname)\t%(contents:subject)' \
            "refs/remotes/$remote" | awk -F'\t' -v r="$remote" -v b="$base" -v sb="$skip_base" -v G="$G" -v D="$D" -v N="$N" '
                $1 == r "/HEAD" { next }
                sb == 1 && $1 == b { next }
                {
                    short = $1; sub("^" r "/", "", short)
                    printf "%s\t%s%s%s  %s%s · %s · %s%s\n", $1, G, short, N, D, $2, $3, $4, N
                }'
    }

    while true; do
        rows=$(list_refs 1)
        if [ -z "$rows" ]; then
            printf 'No other remote branches on %s (base: %s). Press r to fetch or q to exit: ' "$remote" "$base"
            read -rsn1 k; echo
            case $k in r|R) git fetch --prune "$remote"; continue ;; *) exit 0 ;; esac
        fi
        out=$(printf '%s\n' "$rows" | FZF_DEFAULT_OPTS= FZF_DEFAULT_OPTS_FILE=/dev/null fzf \
            --ansi --no-sort --layout=reverse --delimiter=$'\t' --with-nth=2 \
            --prompt="${repo##*/} (${base#*/})> " \
            --header="enter: diff (B-A) · ^l: log · ^b: base ($base) · ^r: fetch · esc: quit" \
            --expect=ctrl-l,ctrl-b,ctrl-r \
            --preview="\"$self\" --preview \"$base\" {1}" \
            --preview-window='right:50%:wrap') || exit 0
        key=$(sed -n '1p' <<<"$out")
        ref=$(sed -n '2p' <<<"$out" | cut -f1)
        case $key in
            ctrl-r)
                printf '\033[2mFetching %s...\033[0m\n' "$remote"
                git fetch --prune "$remote"
                continue ;;
            ctrl-b)
                new_base=$(list_refs 0 | FZF_DEFAULT_OPTS= FZF_DEFAULT_OPTS_FILE=/dev/null fzf \
                    --ansi --no-sort --layout=reverse --delimiter=$'\t' --with-nth=2 \
                    --prompt="base A> " --header="pick base branch A (current: $base)" | cut -f1)
                [ -n "$new_base" ] && base=$new_base
                continue ;;
        esac
        [ -n "$ref" ] || continue
        if [ "$key" = ctrl-l ]; then
            hunk log "$base..$ref"
        else
            mb=$(git merge-base "$base" "$ref" 2>/dev/null)
            if [ -n "$mb" ] && git diff --quiet "$mb" "$ref" 2>/dev/null; then
                printf '\nNo diff between %s and %s (any key returns)' "$base" "$ref"
                read -rsn1
            elif [ -n "$mb" ]; then
                hunk diff "$mb" "$ref"
            else
                hunk diff "$base" "$ref"
            fi
        fi
    done
fi

# push: push -u the current branch; if that fails, offer push --force-with-lease (default no)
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

# everything: one patch, grouped in hunk's sidebar by a fake top folder: unstaged, staged, one per commit
part() { local d=$1; shift; git -c core.quotepath=off "$@" --no-color --no-ext-diff --no-renames --src-prefix="a/$d/" --dst-prefix="b/$d/"; }
everything() {
    local f n=3 range h label
    part 01-unstaged diff
    while IFS= read -r -d '' f; do part 01-unstaged diff --no-index /dev/null "$f"; done < <(git ls-files --others --exclude-standard -z)
    part 02-staged diff --cached
    # commits not on the default branch; none (working on it) -> the last 10
    range=HEAD
    ref=$(default_ref) && [ "$(git rev-list --count "$ref..HEAD")" != 0 ] && range="$ref..HEAD"
    while read -r h label; do
        label=$(printf '%s' "$label" | tr -cs 'A-Za-z0-9._' '-' | cut -c1-50)
        part "$(printf '%02d' $n)-$h-${label%-}" show --format= "$h"
        n=$((n + 1))
    done < <(git log --no-merges -n "$([ "$range" = HEAD ] && echo 10 || echo 50)" --format='%h %s' "$range" 2>/dev/null)
}
patch=$(mktemp -t hunk-all)
everything >"$patch"
if [ -s "$patch" ]; then hunk patch "$patch"; else echo "nothing to show in $repo (any key closes)"; read -rsn1; fi
rm -f "$patch"
