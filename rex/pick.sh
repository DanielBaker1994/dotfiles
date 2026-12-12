#!/usr/bin/env bash
# pick.sh: Rex prefix+w/n. fzf over live Rex sessions, sesh.toml sessions and zoxide folders; shows the pick in the app.
#   pick.sh CLIENT                    prefix+w popup (init.lua pick_session): enter opens, esc closes
#   pick.sh --newprompt CLIENT        prefix+n popup (init.lua new_session): fzf as a line editor (readline keys) with suggestions
#                                     (~/jira folders, Bansho tickets, zoxide/sesh/path completion), empty ⏎ = ~/jira/<date>;
#                                     then worktrees y/n + repos in the same popup, then --new
#   pick.sh --new CLIENT NAME [REPO…] ~/jira/NAME (Twigly worktrees with REPOs), open it
#   pick.sh --suggest QUERY | --default-name | --resolve KEY QUERY KIND VALUE SHOWN   (what the prompt uses; rex/test_newsession.sh)
#   pick.sh --agents CLIENT           prefix+a: panes reporting a program status (Claude…) in every session; enter jumps there
# prefix+w also lists the ssh hosts of ~/external/rex/ssh-hosts.toml (rex/rexssh.py): enter logs in and types their lines.
# Showing a session = `rex -C CLIENT do session.select` (Rex Settings > General > Remote Control on; setup.sh checks it).
# prefix+n settings (~/external/dotfiles.toml): worktree_on_create, new-session-default (strftime pattern, default %Y-%m-%d).
# Bansho tickets: any *jira*/*ticket*/*issue* *.json under ~/.config/bansho (or $BANSHO_DIR) holding objects with a Jira "key" + "summary".
# Log: ~/Library/Logs/dotfiles/rex-pick.log
set -uo pipefail
# Rex starts the popup without a login shell, where `env bash` is macOS's bash 3.2: use Homebrew's
((BASH_VERSINFO[0] >= 5)) || for b in /opt/homebrew/bin/bash /usr/local/bin/bash; do [ -x "$b" ] && exec "$b" "$0" "$@"; done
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
    local mode=${1:-all} live labels tmp
    live="$(rex ls --json 2>/dev/null)"
    labels="$(jq -c '[.sessions[].label]' <<<"$live")"
    # live sessions first (fzf draws them at once); the slower sources load in parallel meanwhile
    [ "$mode" != dirs ] && jq -r --arg G "$G" --arg N "$N" '.sessions[] | "live\t\(.session_id)\t\t\t\($G)● \(.label)\($N)"' <<<"$live"
    [ "$mode" = live ] && return
    tmp=$(mktemp -d)
    if [ "$mode" = all ]; then
        # sesh entries (sesh.toml + ~/external imports) and rexssh hosts, minus names already live
        sesh list -c --json 2>/dev/null | jq -r --argjson live "$labels" --arg D "$D" --arg N "$N" --arg H "$HOME" '
            .[] | select(.Name as $n | $live | index($n) | not) |
            "open\t\(.Name)\t\(.Path)\t\(.StartupCommand)\t  \(.Name) \($D)\(if .StartupCommand != "" then .StartupCommand else (.Path | sub("^" + $H; "~")) end)\($N)"' >"$tmp/sesh" &
        "${self%/*}/rexssh.py" --list 2>/dev/null | jq -R -r --argjson live "$labels" --arg D "$D" --arg N "$N" '
            select(length > 0 and (. as $n | $live | index($n) | not)) | "ssh\t\(.)\t\t\t  ⇄ \(.) \($D)ssh\($N)"' >"$tmp/ssh" &
    fi
    zoxide query -l 2>/dev/null | head -200 | awk -v D="$D" -v N="$N" -v H="$HOME" '{
        n = $0; sub(/.*\//, "", n); s = $0; if (index(s, H) == 1) s = "~" substr(s, length(H) + 1)
        printf "open\t%s\t%s\t\t  %s%s%s\n", n, $0, D, s, N }' >"$tmp/dirs" &
    wait
    cat "$tmp/sesh" "$tmp/ssh" "$tmp/dirs" 2>/dev/null
    rm -rf "$tmp"
}

# preview KIND ID PATH CMD: a live session's focused pane, else the folder
preview() {
    [ -f "$HOME/Library/Caches/dotfiles/pick-trace" ] && echo "preview $EPOCHREALTIME" >>"$HOME/Library/Caches/dotfiles/pick-trace"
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

# ============================================================ prefix+n: new session prompt
WT="${self%/*}/../bash/worktree.sh"
settings="$HOME/external/dotfiles.toml"
# toml FILE KEY: the value (same as bash/worktree.sh)
toml() { { sed -nE "s/^[[:space:]]*$2[[:space:]]*=[[:space:]]*//p" "$1" 2>/dev/null || true; } | tail -1 | sed -E 's/[[:space:]]*#.*$//; s/^"(.*)"$/\1/'; }
TILDE='~'   # ${x/#$HOME/\~} keeps the backslash in bash 3.2
lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }
# where new sessions go (Twigly's worktree_base, default ~/jira); the prompt exports NEW_BASE so reloads don't ask again
jira_base() { local b=${NEW_BASE:-}; [ -n "$b" ] || b=$("$WT" --settings 2>/dev/null | sed -n 2p); echo "${b:-$HOME/jira}"; }

# default_name: the name for an empty ⏎: new-session-default pattern (strftime, default %Y-%m-%d), then -2, -3 while ~/jira/NAME exists
default_name() {
    local base pat first name n=2
    base=$(jira_base); pat=$(toml "$settings" new-session-default); pat=${pat:-%Y-%m-%d}
    first=$(date "+$pat"); name=$first
    while [ -e "$base/$name" ]; do name=$first-$n; n=$((n + 1)); done
    echo "$name"
}

# filt QUERY: stdin "VALUE<tab>REST" lines -> those containing QUERY (any case), VALUE-prefix matches first; no query = all
filt() {
    awk -F'\t' -v q="$(lower "$1")" '{ v = tolower($1); a = tolower($0)
        if (q == "" || index(v, q) == 1) p[++np] = $0; else if (index(a, q)) r[++nr] = $0 }
        END { for (i = 1; i <= np; i++) print p[i]; for (i = 1; i <= nr; i++) print r[i] }'
}

# tickets: "KEY<tab>TITLE" from Bansho's polled Jira data (cached in ~/Library/Caches/dotfiles/new-tickets.tsv); nothing when absent
tickets() {
    local dir=${BANSHO_DIR:-$HOME/.config/bansho} cache="$HOME/Library/Caches/dotfiles/new-tickets.tsv"
    local src=(-ipath '*jira*' -o -ipath '*ticket*' -o -ipath '*issue*')
    [ -d "$dir" ] || return 0
    if [ ! -f "$cache" ] || [ -n "$(find "$dir" -maxdepth 3 -type f -iname '*.json' \( "${src[@]}" \) -newer "$cache" 2>/dev/null | head -1)" ]; then
        mkdir -p "${cache%/*}"
        find "$dir" -maxdepth 3 -type f -iname '*.json' \( "${src[@]}" \) -print0 2>/dev/null | xargs -0 jq -r '
            [.. | objects | select((.key? // "") | type == "string" and test("^[A-Z][A-Z0-9]+-[0-9]+$"))] | .[] |
            select(((.fields.status.name? // .status.name? // .status? // "") | tostring | test("^(done|closed|resolved)$"; "i")) | not) |
            "\(.key)\t\((.fields.summary? // .summary? // .title? // "") | tostring | gsub("[\t\n]"; " "))"' 2>/dev/null |
            awk -F'\t' '!seen[$1]++' >"$cache.$$" && mv "$cache.$$" "$cache"
        rm -f "$cache.$$"
    fi
    cat "$cache" 2>/dev/null
}

# suggest QUERY: rows "KIND<tab>VALUE<tab>SHOWN" for the prompt, best first (kinds: default jira ticket dir zoxide sesh)
suggest() {
    local q=$1 base line part dir fsdir H=$HOME qn
    base=$(jira_base)
    srow() { printf '%s\t%s\t  %s %s%s%s\n' "$1" "$2" "$3" "$D" "$4" "$N"; }
    if [[ $q == [~/.]* ]]; then
        case $q in
            "~") srow dir "~/" "~/" "home" ;;
            ".") srow dir "./" "./" "here"; srow dir "../" "../" "parent" ;;
            "..") srow dir "../" "../" "parent" ;;
        esac
        if [[ $q == */* ]]; then   # live completion: the children of the folder typed so far
            dir=${q%/*}/; part=${q##*/}; fsdir=${dir/#\~/$H}
            { if [[ $part == .* ]]; then ls -1pA "$fsdir"; else ls -1p "$fsdir"; fi; } 2>/dev/null | sed -n 's#/$##p' | sort -f |
                awk -v q="$(lower "$part")" 'q == "" || index(tolower($0), q) == 1' | head -40 |
                while IFS= read -r line; do srow dir "$dir$line/" "$dir$line/" "dir"; done
        fi
        qn=${q/#"$H"/$TILDE}
        { zoxide query -l 2>/dev/null | head -300 | sed "s#^$H#~#" | awk '{ printf "%s/\tzoxide\n", $0 }' | filt "$qn" | head -8
          sed -nE 's/^[[:space:]]*path[[:space:]]*=[[:space:]]*"(.*)"/\1/p' "$H/external/sesh.toml" "$H/external/sesh-created.toml" 2>/dev/null |
              sed "s#^$H#~#" | awk '{ printf "%s/\tsesh\n", $0 }' | filt "$qn" | head -8
        } | awk -F'\t' '!seen[$1]++' | while IFS=$'\t' read -r line part; do srow "$part" "$line" "$line" "$part"; done
        return 0
    fi
    [ -z "$q" ] && { line=$(default_name); srow default "$line" "$line" "default · empty ⏎"; }
    ls -1tp "$base" 2>/dev/null | sed -n 's#/$#\t#p' | filt "$q" | head -15 | while IFS=$'\t' read -r line part; do srow jira "$line" "$line" "~/jira"; done
    tickets | filt "$q" | head -15 | while IFS=$'\t' read -r line part; do
        printf 'ticket\t%s\t  %s  %s %sticket%s\n' "$line" "$line" "$part" "$D" "$N"; done
}

# resolve KEY QUERY KIND VALUE SHOWN: what ⏎ / ⌥⏎ creates. ⌥⏎ = the typed text; ⏎ = the highlighted suggestion when the
# input is empty or starts it (a ticket also matches by title), else the typed text. Nothing at all = the default name.
resolve() {
    local key=$1 q=$2 kind=$3 val=$4 shown=${5:-} out lq lv
    q=${q#"${q%%[![:space:]]*}"}; q=${q%"${q##*[![:space:]]}"}
    lq=$(lower "$q"); lv=$(lower "$val")
    if [ "$key" = alt-enter ] || [ -z "$val" ]; then out=$q
    elif [ -z "$q" ] || [[ $lv == "$lq"* ]]; then out=$val
    elif [ "$kind" = ticket ] && [[ $(lower "$shown") == *"$lq"* ]]; then out=$val
    else out=$q; fi
    while [[ $out == ?*/ ]]; do out=${out%/}; done
    [ -n "$out" ] || out=$(default_name)
    echo "$out"
}

new_header() {
    local base st; base=$(jira_base); st=$("$WT" --state 2>/dev/null)
    printf 'empty ⏎ → %s/%s · worktrees: %s (^t flips)\n⏎ create · tab complete · ⌥⏎ as typed · ^w word · esc' \
        "${base/#"$HOME"/$TILDE}" "$(default_name)" "${st:-ask}"
}

fzfq() { FZF_DEFAULT_OPTS= FZF_DEFAULT_OPTS_FILE=/dev/null fzf --ansi --no-sort --layout=reverse "$@"; }

# newprompt CLIENT: name (fzf as a line editor + suggestions) -> worktrees y/n -> repos -> new_session
newprompt() {
    local client=$1 out rc q key sel kind val shown input state yes repos=() r base
    export NEW_BASE; NEW_BASE=$(jira_base); base=$NEW_BASE
    out=$(suggest '' | fzfq --disabled --print-query --expect=alt-enter --delimiter=$'\t' --with-nth=3 \
        --prompt='✚ ' --border-label=' new session ' --header="$(new_header)" \
        --bind 'ctrl-n:down,ctrl-p:up,ctrl-k:kill-line,ctrl-y:yank,ctrl-a:beginning-of-line,ctrl-e:end-of-line' \
        --bind 'ctrl-u:unix-line-discard,ctrl-w:backward-kill-word,ctrl-h:backward-delete-char,alt-b:backward-word,alt-f:forward-word' \
        --bind "change:reload('$self' --suggest {q})" \
        --bind "tab:transform-query([ -n {2} ] && printf %s {2} || printf %s \"\$FZF_QUERY\")+reload('$self' --suggest {q})" \
        --bind "ctrl-t:execute-silent('$self' --wt-flip)+transform-header('$self' --header)")
    rc=$?
    [ "$rc" -ge 2 ] && exit 0
    { IFS= read -r q; IFS= read -r key; IFS= read -r sel; } <<<"$out"
    IFS=$'\t' read -r kind val shown <<<"$sel"
    input=$(resolve "$key" "$q" "$kind" "$val" "$shown")
    say "prompt: query='$q' key='$key' pick='$val' -> $input"
    if [ -d "${input/#\~/$HOME}" ] || [ -d "$base/$input" ]; then   # exists: just open it
        new_session "$client" "$input"; return
    fi
    state=$("$WT" --state)
    if [ "$state" = ask ]; then
        yes=$(printf 'true\tYes, worktrees\nfalse\tNo, plain folder\n' | fzfq --delimiter=$'\t' --with-nth=2 --prompt='worktrees? ' \
            --border-label=" $input " --header='saved; ^t in the name prompt flips it' \
            --bind 'ctrl-n:down,ctrl-p:up' | cut -f1) || exit 0
        [ -n "$yes" ] || exit 0
        "$WT" --set "$yes"; state=$([ "$yes" = true ] && echo on || echo off)
    fi
    if [[ $state == on* ]] && grep -qs '^path = ' "$HOME/external/twigly.toml"; then
        out=$(sed -n 's/^path = "\(.*\)"/\1/p' "$HOME/external/twigly.toml" | fzfq --multi --marker='✓ ' \
            --prompt="repos for ${input##*/} > " --border-label=' worktrees ' --header='all selected · space/tab untick · ^a none/all · ⏎ create · esc' \
            --bind 'load:select-all,space:toggle+down,tab:toggle+down,ctrl-a:toggle-all,ctrl-n:down,ctrl-p:up') || exit 0
        while IFS= read -r r; do [ -n "$r" ] && repos+=("$r"); done <<<"$out"
    fi
    new_session "$client" "$input" ${repos[@]+"${repos[@]}"}
}

case "${1:-}" in
    --agents) shift; agents "$@"; exit ;;
    --list) rows "${2:-all}"; exit ;;
    --preview) shift; preview "$@"; exit ;;
    --kill) rex kill "$2" >/dev/null 2>&1; exit ;;
    --new) shift; new_session "$@"; exit ;;
    --newprompt) shift; newprompt "${1:-}"; exit ;;
    --suggest) suggest "${2:-}"; exit ;;
    --default-name) default_name; exit ;;
    --resolve) shift; resolve "$@"; exit ;;
    --header) new_header; exit ;;
    --wt-flip) if "$WT" --state | grep -q '^on'; then "$WT" --set false; else "$WT" --set true; fi; exit ;;
    -h|--help) sed -n '2,14p' "$self"; exit ;;
esac
client=${1:-}
# timing: touch ~/Library/Caches/dotfiles/pick-trace, press prefix+w; file gets key (init.lua) / start / ui / preview / loaded, epoch s
trace="$HOME/Library/Caches/dotfiles/pick-trace"; tbind=()
[ -f "$trace" ] && { echo "start $EPOCHREALTIME" >>"$trace"; tbind=(--bind "start:execute-silent(echo ui \$EPOCHREALTIME >> '$trace')" --bind "load:execute-silent(echo loaded \$EPOCHREALTIME >> '$trace')"); }
pick="$(rows all | FZF_DEFAULT_OPTS= FZF_DEFAULT_OPTS_FILE=/dev/null fzf --ansi --no-sort --layout=reverse \
    --delimiter=$'\t' --with-nth=5 --prompt='⚡ ' --border-label=' sessions ' \
    --header='enter open · esc close · ^n/^p move · ^a all · ^s live · ^x folders · ^d kill · ⇄ = ssh host' \
    --bind 'ctrl-n:down,ctrl-p:up' \
    --bind "ctrl-a:change-prompt(⚡ )+reload('$self' --list all)" \
    --bind "ctrl-s:change-prompt(● )+reload('$self' --list live)" \
    --bind "ctrl-x:change-prompt(📁 )+reload('$self' --list dirs)" \
    --bind "ctrl-d:execute-silent([ {1} = live ] && '$self' --kill {2})+reload('$self' --list all)" \
    --preview "'$self' --preview {1} {2} {3} {4}" --preview-window='right,55%' ${tbind[@]+"${tbind[@]}"})" || exit 0
# cut, not read: IFS=tab would merge the empty fields
f() { cut -f"$1" <<<"$pick"; }
case "$(f 1)" in
    live) show "$client" "$(f 2)" ;;
    ssh) "${self%/*}/rexssh.py" "$(f 2)" ${client:+--client "$client"} || fail "rexssh $(f 2) failed (above)" ;;
    *) open_entry "$client" "$(f 2)" "$(f 3)" "$(f 4)" ;;
esac
