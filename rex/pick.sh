#!/usr/bin/env bash
# pick.sh: Rex prefix+w/n. fzf over live Rex sessions, sesh.toml sessions and zoxide folders; shows the pick in the app.
#   pick.sh CLIENT                    prefix+w popup (init.lua pick_session): enter opens, esc closes
#   pick.sh --new CLIENT NAME [REPO…] prefix+n (init.lua new_session): ~/jira/NAME (Twigly worktrees with REPOs), open it
#   pick.sh --agents CLIENT           prefix+a: panes reporting a program status (Claude…) in every session; enter jumps there
# prefix+w also lists the ssh hosts of ~/external/rex/ssh-hosts.toml (rex/rexssh.py): enter logs in and types their lines.
# Showing a session = `rex -C CLIENT do session.select` (Rex Settings > General > Remote Control on; setup.sh checks it).
# Log: ~/Library/Logs/dotfiles/rex-pick.log
set -uo pipefail
REX_DIR="$HOME/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS"
export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH:$REX_DIR"
self="${BASH_SOURCE[0]}"
log="$HOME/Library/Logs/dotfiles/rex-pick.log"
mkdir -p "${log%/*}"
say() { printf '%s %s\n' "$(date '+%FT%T')" "$*" >>"$log"; }
G=$'\033[32m' D=$'\033[2m' R=$'\033[31m' N=$'\033[0m'

# fail MSG: log it; in the popup also show it until a key is pressed
fail() {
    say "ERROR $*"
    [ -t 1 ] && { printf '\n%s%s%s\n%s(log: %s; any key closes)%s' "$R" "$*" "$N" "$D" "${log/#"$HOME"/\~}" "$N"; read -rsn1; }
    exit 1
}

# show CLIENT SESSION_ID: make the app show that session
show() {
    local out
    out=$(rex ${1:+-C "$1"} do session.select session_id="$2" 2>&1) && { say "show $2"; return 0; }
    fail "could not show the session: $out"
}

# open CLIENT NAME PATH CMD: the live session labelled NAME, else a new one in PATH running CMD (then a shell)
open_entry() {
    local client=$1 name=$2 path=$3 cmd=${4:-} id
    id=$(rex ls --json | jq -r --arg n "$name" '[.sessions[] | select(.label == $n)][0].session_id // empty')
    if [ -z "$id" ]; then
        local argv=(rex new "$name" -c "${path/#\~/$HOME}" --window "$name" --json)
        [ -n "$cmd" ] && argv+=(-- /bin/bash -c "$cmd; exec \"\${SHELL:-/bin/bash}\" -l")
        id=$("${argv[@]}" 2>&1 | jq -r '.session_id // empty' 2>/dev/null)
        [ -n "$id" ] || fail "rex new $name failed (path $path)"
        say "created $name in $path${cmd:+ running $cmd}"
    fi
    show "$client" "$id"
}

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
    if [ "$mode" = all ]; then
        "${self%/*}/rexssh.py" --list 2>/dev/null | while IFS= read -r host; do
            cut -f2 <<<"$live" | grep -qxF -- "$host" && continue
            printf 'ssh\t%s\t\t\t  ⇄ %s %sssh%s\n' "$host" "$host" "$D" "$N"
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
        [ -n "$b" ] && rex capture -s "$2" -b "$b" --trim 2>/dev/null | tail -n "${FZF_PREVIEW_LINES:-40}"
    else
        [ -n "$4" ] && printf '$ %s\n\n' "$4"
        ls -1p "$3" 2>/dev/null | head -n 60
    fi
}

# new CLIENT NAME [REPO…]: folder path as is; else ~/jira/NAME, with Twigly worktrees when REPOs are given
new_session() {
    local client=$1 input=$2 path name base dir
    shift 2
    path="${input/#\~/$HOME}" name="${path##*/}"
    say "---- new $input ${*:-}"
    if [ ! -d "$path" ]; then
        base=$("$HOME/.dotfiles/bash/worktree.sh" --settings | sed -n 2p)
        path="${base:-$HOME/jira}/$name"
        if (($#)); then
            dir=$("$HOME/.dotfiles/bash/worktree.sh" "$name" "$@" 2>>"$log" | tail -1)
            [ -d "$dir" ] && path=$dir || say "worktrees failed (see above): plain folder"
        fi
        mkdir -p "$path" || fail "can't create $path"
    fi
    zoxide add "$path" 2>/dev/null
    # remember it for prefix+w unless sesh already knows the name
    sesh list -c 2>/dev/null | grep -qxF -- "$name" ||
        printf '\n[[session]]\nname = "%s"\npath = "%s"\n' "$name" "${path/#"$HOME"/\~}" >>"$HOME/external/sesh-created.toml"
    open_entry "$client" "$name" "$path"
}

# agent rows: KIND=agent, session, block, window, shown text (state · app · session · tab)
agent_rows() {
    local sid label bid wid st
    rex ls --json | jq -r '.sessions[] | [.session_id, .label] | @tsv' | while IFS=$'\t' read -r sid label; do
        rex block ls -s "$sid" --json 2>/dev/null | jq -r '.blocks[] | select(.placement == "placed") | [.block_id, .window_id] | @tsv' |
            while IFS=$'\t' read -r bid wid; do
                st=$(rex block call -s "$sid" -b "$bid" program_status 2>/dev/null | jq -r '.records[0] // empty | "\(.state)\t\(.effective_app // .app)"')
                [ -n "$st" ] || continue
                tab=$(rex session inspect "$sid" --json | jq -r --arg w "$wid" '.windows[] | select(.window_id == $w) | .label')
                printf 'agent\t%s\t%s\t%s\t  %-8s %s  %s%s · %s%s\n' "$sid" "$bid" "$wid" "$(cut -f1 <<<"$st")" "$(cut -f2 <<<"$st")" "$D" "$label" "$tab" "$N"
            done
    done
}

agents() {
    local client=${1:-} pick
    pick="$(agent_rows | FZF_DEFAULT_OPTS= FZF_DEFAULT_OPTS_FILE=/dev/null fzf --ansi --no-sort --layout=reverse \
        --delimiter=$'\t' --with-nth=5 --prompt='🤖 ' --border-label=' agents ' \
        --header='enter jump · esc close · ^n/^p move' --bind 'ctrl-n:down,ctrl-p:up' \
        --preview "rex capture -s {2} -b {3} --trim | tail -n \${FZF_PREVIEW_LINES:-40}" --preview-window='right,55%')" || exit 0
    rex ${client:+-C "$client"} do session.select session_id="$(cut -f2 <<<"$pick")" window_id="$(cut -f4 <<<"$pick")" >/dev/null 2>&1 ||
        fail "could not show that session"
    rex focus -s "$(cut -f2 <<<"$pick")" "$(cut -f3 <<<"$pick")" >/dev/null 2>&1
    say "agent $(cut -f3 <<<"$pick")"
}

case "${1:-}" in
    --agents) shift; agents "$@"; exit ;;
    --list) rows "${2:-all}"; exit ;;
    --preview) shift; preview "$@"; exit ;;
    --kill) rex kill "$2" >/dev/null 2>&1; exit ;;
    --new) shift; new_session "$@"; exit ;;
    -h|--help) sed -n '2,6p' "$self"; exit ;;
esac
client=${1:-}
pick="$(rows all | FZF_DEFAULT_OPTS= FZF_DEFAULT_OPTS_FILE=/dev/null fzf --ansi --no-sort --layout=reverse \
    --delimiter=$'\t' --with-nth=5 --prompt='⚡ ' --border-label=' sessions ' \
    --header='enter open · esc close · ^n/^p move · ^a all · ^s live · ^x folders · ^d kill · ⇄ = ssh host' \
    --bind 'ctrl-n:down,ctrl-p:up' \
    --bind "ctrl-a:change-prompt(⚡ )+reload('$self' --list all)" \
    --bind "ctrl-s:change-prompt(● )+reload('$self' --list live)" \
    --bind "ctrl-x:change-prompt(📁 )+reload('$self' --list dirs)" \
    --bind "ctrl-d:execute-silent([ {1} = live ] && '$self' --kill {2})+reload('$self' --list all)" \
    --preview "'$self' --preview {1} {2} {3} {4}" --preview-window='right,55%')" || exit 0
# cut, not read: IFS=tab would merge the empty fields
f() { cut -f"$1" <<<"$pick"; }
case "$(f 1)" in
    live) show "$client" "$(f 2)" ;;
    ssh) "${self%/*}/rexssh.py" "$(f 2)" ${client:+--client "$client"} || fail "rexssh $(f 2) failed (above)" ;;
    *) open_entry "$client" "$(f 2)" "$(f 3)" "$(f 4)" ;;
esac
