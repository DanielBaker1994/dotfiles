#!/usr/bin/env bash
# pick.sh: Rex prefix+w popup: fzf over live Rex sessions, sesh.toml sessions and zoxide folders; writes the pick to OUT.
#   pick.sh OUT            (init.lua's pick_session runs it in a floating pane, then switches/creates the session)
#   pick.sh --list [all|live|dirs]   the rows (tab-separated: kind, id, path, command, shown text)
# OUT gets one line: "live<TAB>SESSION_ID" or "open<TAB>NAME<TAB>PATH<TAB>STARTUP_COMMAND".
set -uo pipefail
export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
self="${BASH_SOURCE[0]}"
G=$'\033[32m' D=$'\033[2m' N=$'\033[0m'

rows() {
    local mode=${1:-all} live
    live="$(rex ls --json 2>/dev/null | jq -r '.sessions[] | [.session_id, .label] | @tsv')"
    if [ "$mode" != dirs ]; then
        while IFS=$'\t' read -r id label; do
            [ -n "$id" ] && printf 'live\t%s\t\t\t%s● %s%s\n' "$id" "$G" "$label" "$N"
        done <<<"$live"
    fi
    [ "$mode" = live ] && return
    # sesh entries (sesh.toml + ~/external imports) whose name is not already a live session
    if [ "$mode" = all ]; then
        sesh list -c --json 2>/dev/null | jq -r '.[] | [.Name, .Path, .StartupCommand] | @tsv' |
            while IFS=$'\t' read -r name path cmd; do
                cut -f2 <<<"$live" | grep -qxF -- "$name" && continue
                printf 'open\t%s\t%s\t%s\t  %s %s%s%s\n' "$name" "$path" "$cmd" "$name" "$D" "${cmd:-${path/#"$HOME"/\~}}" "$N"
            done
    fi
    zoxide query -l 2>/dev/null | head -200 | while IFS= read -r path; do
        printf 'open\t%s\t%s\t\t  %s%s%s\n' "${path##*/}" "$path" "$D" "${path/#"$HOME"/\~}" "$N"
    done
}

# preview KIND ID PATH CMD: a live session's focused pane, else the folder
preview() {
    if [ "$1" = live ]; then
        local b
        b="$(rex session inspect "$2" --json 2>/dev/null | jq -r '.active_window_id as $a | .windows[] | select(.window_id == $a) | .focused_block_id')"
        [ -n "$b" ] && rex capture -b "$b" --trim 2>/dev/null | tail -n "${FZF_PREVIEW_LINES:-40}"
    else
        [ -n "$4" ] && printf '$ %s\n\n' "$4"
        ls -1p "$3" 2>/dev/null | head -n 60
    fi
}

case "${1:-}" in
    --list) rows "${2:-all}"; exit ;;
    --preview) shift; preview "$@"; exit ;;
    --kill) rex kill "$2" >/dev/null 2>&1; exit ;;
    "") sed -n '2,5p' "$self" >&2; exit 2 ;;
esac
out=$1
pick="$(rows all | FZF_DEFAULT_OPTS= FZF_DEFAULT_OPTS_FILE=/dev/null fzf --ansi --no-sort --layout=reverse \
    --delimiter=$'\t' --with-nth=5 --prompt='⚡ ' --border-label=' sessions ' \
    --header='enter open · ^a all · ^s live · ^x folders · ^d kill live session' \
    --bind "ctrl-a:change-prompt(⚡ )+reload('$self' --list all)" \
    --bind "ctrl-s:change-prompt(● )+reload('$self' --list live)" \
    --bind "ctrl-x:change-prompt(📁 )+reload('$self' --list dirs)" \
    --bind "ctrl-d:execute-silent([ {1} = live ] && '$self' --kill {2})+reload('$self' --list all)" \
    --preview "'$self' --preview {1} {2} {3} {4}" --preview-window='right,55%')" || exit 0
# cut, not read: IFS=tab would merge the empty fields
f() { cut -f"$1" <<<"$pick"; }
kind=$(f 1) id=$(f 2) path=$(f 3) cmd=$(f 4)
if [ "$kind" = live ]; then printf 'live\t%s\n' "$id" >"$out"
else printf 'open\t%s\t%s\t%s\n' "$id" "$path" "$cmd" >"$out"; fi
