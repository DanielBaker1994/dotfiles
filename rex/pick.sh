#!/usr/bin/env bash
# pick.sh: what Rex prefix+w/n need outside init.lua.
#   pick.sh --refresh                 sync ~/jira into zoxide + ~/external/sesh-created.toml and save prefix+w's rows (--rows prints them)
#   pick.sh --dismiss KIND NAME PATH [MENU]  prefix+w ^d: asks Close / Dismiss / Remove (from zoxide + the sesh TOMLs) / Cancel, then does it
#   pick.sh --forget KIND NAME PATH   take it out of zoxide and the sesh TOMLs (the folder itself is never touched)
#   pick.sh --sync-jira               add every ~/jira/* folder to zoxide and ~/external/sesh-created.toml (idempotent)
#   pick.sh --open CLIENT NAME PATH [CMD]   show the session NAME, creating it in PATH (running CMD) if not live
#   pick.sh --newprompt CLIENT        prefix+n popup (init.lua new_session): fzf as a line editor (readline keys) with zsh-like autocomplete
#                                     (~/jira folders, Bansho tickets, zoxide/sesh/path completion), empty ⏎ = ~/jira/YYYY_MM_DD_a;
#                                     then worktrees y/n + repos in the same popup, then --new
#   pick.sh --new CLIENT NAME [REPO…] existing/new path as-is, or ~/jira/NAME (Twigly worktrees with REPOs), open it
#   pick.sh --new-size                COLS ROWS the prefix+n popup needs (cached for init.lua)
#   pick.sh --suggest QUERY | --default-name | --resolve QUERY FOLDER ROWQUERY | --expand-path INPUT   (rex/test_newsession.sh)
# Showing a session = `rex -C CLIENT do session.select` (Rex Settings > General > Remote Control on; setup.sh checks it).
# prefix+n settings (~/external/dotfiles.toml): worktree_on_create, new-session-default (strftime pattern, default %Y_%m_%d + _{a-z}).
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
G=$'\033[32m' D=$'\033[38;2;154;165;206m' R=$'\033[38;2;255;143;163m' N=$'\033[0m'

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

# fold_roots: stdin paths -> stdout, each folded to its top folder (~/.dotfiles, ~/src/<repo>, <jira_base>/<name>), first hit wins; ~/Library is dropped
fold_roots() {
    awk -v H="$HOME" -v B="$(jira_base)" '
        function root(p, pre,   r) { r = substr(p, length(pre) + 2); sub(/\/.*/, "", r); return r == "" ? "" : pre "/" r }
        { p = $0; sub(/\/+$/, "", p); if (p == "" || p == H "/Library" || index(p, H "/Library/") == 1) next; r = p
          if (p == H "/.dotfiles" || index(p, H "/.dotfiles/") == 1) r = H "/.dotfiles"
          else if (index(p, H "/src/") == 1) r = root(p, H "/src")
          else if (index(p, B "/") == 1) r = root(p, B)
          if (r != "" && !seen[r]++) print r }'
}

ROWS="$HOME/Library/Caches/dotfiles/pick-rows.tsv"
DISMISSED="$HOME/Library/Caches/dotfiles/pick-dismissed.txt"

# rows: what prefix+w lists besides live sessions, "KIND<tab>NAME<tab>PATH<tab>CMD<tab>FOLDER" (init.lua drops the live names)
# open = saved in a sesh TOML, except ssh shortcuts and entries without a folder of their own (none, or ~)
# dir = a visited ~/src/<repo> or <jira_base>/<name> no saved session has, A-Z (not zoxide's order: every cd changes that); dismissed rows left out
rows() {
    local tmp base
    base=$(jira_base)
    tmp=$(mktemp -d)
    sesh list -c --json 2>/dev/null | jq -r --arg H "$HOME" '(. // [])[] |
        (.Path | sub("^~(?=/|$)"; $H) | sub("/+$"; "")) as $p |
        select($p != "" and $p != $H and (.StartupCommand | test("^\\s*ssh\\s") | not)) |
        (if $p | startswith($H + "/") then "~" + $p[($H | length):] else $p end) as $folder |
        "open\t\(.Name)\t\($p)\t\(.StartupCommand)\t\($folder)"' >"$tmp/sesh" &
    zoxide query -l 2>/dev/null | fold_roots | while IFS= read -r p; do
        [[ $p == "$HOME/src/"* || $p == "$base/"* ]] && [[ -d "$p" ]] || continue
        printf 'dir\t%s\t%s\t\t%s\n' "${p##*/}" "$p" "${p/#"$HOME"/$TILDE}"
    done | sort -f >"$tmp/dirs" &
    wait
    cat "$tmp/sesh" "$tmp/dirs" 2>/dev/null | awk -F'\t' -v D="$DISMISSED" '
        BEGIN { while ((getline l < D) > 0) gone[l] = 1 }
        $1 == "dir" && seen[$3] { next }
        { seen[$3] = 1 }
        !gone[$1 "\t" ($1 == "dir" ? $3 : $2)]'
    rm -rf "$tmp"
}

# sync_jira: retroactively/automatically add every ~/jira/* folder to zoxide and ~/external/sesh-created.toml (idempotent)
sync_jira() {
    local base created="$HOME/external/sesh-created.toml" d name tilde_path added=0
    local -A have_name=() have_path=()
    base=$(jira_base)
    [ -d "$base" ] || return 0
    mkdir -p "${created%/*}"
    [ -f "$created" ] || : >"$created"
    while IFS=$'\t' read -r k v; do
        case $k in
            n) [ -n "$v" ] && have_name["$v"]=1 ;;
            p) v=${v/#\~/$HOME}; while [[ $v == ?*/ ]]; do v=${v%/}; done; [ -n "$v" ] && have_path["$v"]=1 ;;
        esac
    done < <(awk '
        /^[[:space:]]*name[[:space:]]*=/ { s=$0; sub(/^[[:space:]]*name[[:space:]]*=[[:space:]]*"/, "", s); sub(/".*$/, "", s); printf "n\t%s\n", s }
        /^[[:space:]]*path[[:space:]]*=/ { s=$0; sub(/^[[:space:]]*path[[:space:]]*=[[:space:]]*"/, "", s); sub(/".*$/, "", s); printf "p\t%s\n", s }
    ' "${self%/*}/../sesh/sesh.toml" "$HOME/external/sesh.toml" "$created" 2>/dev/null)
    local known="" # what zoxide has: adding a folder again would raise its rank
    command -v zoxide >/dev/null 2>&1 && known=$'\n'$(zoxide query -l 2>/dev/null)$'\n' || known=skip
    shopt -s nullglob
    for d in "$base"/*/; do
        d=${d%/}; name=${d##*/}
        grep -qxF -e "dir	$d" -e "open	$name" "$DISMISSED" 2>/dev/null && continue # forgotten with ^d
        [[ $known == skip || $known == *$'\n'"$d"$'\n'* ]] || zoxide add "$d" 2>/dev/null || true
        if [ -z "${have_path["$d"]+x}" ] && [ -z "${have_name["$name"]+x}" ]; then
            tilde_path="${d/#"$HOME"/$TILDE}"
            printf '\n[[session]]\nname = "%s"\npath = "%s"\n' "$name" "$tilde_path" >>"$created"
            have_path["$d"]=1; have_name["$name"]=1
            added=$((added + 1))
        fi
    done
    shopt -u nullglob
    ((added)) && say "sync_jira: added $added session(s) from $base to ${created/#"$HOME"/$TILDE}"
    return 0
}

# refresh: sync ~/jira and save the rows, so the next prefix+w opens without querying anything
refresh() { sync_jira; mkdir -p "${ROWS%/*}"; rows >"$ROWS.$$" && mv -f "$ROWS.$$" "$ROWS"; }

undismiss() {
    local name=${1:-} path=${2:-}
    [ -f "$DISMISSED" ] || return 0
    local norm=${path/#\~/$HOME}; while [[ $norm == ?*/ ]]; do norm=${norm%/}; done
    awk -F'\t' -v n="$name" -v p="$norm" '$2 != n && $2 != p' "$DISMISSED" >"$DISMISSED.$$" && mv -f "$DISMISSED.$$" "$DISMISSED"
}

# norm_path PATH: ~ expanded, no trailing /
norm_path() { local p=${1/#\~/$HOME}; while [[ $p == ?*/ ]]; do p=${p%/}; done; printf '%s\n' "$p"; }

SESH_TOMLS=("${SESH_TOML:-${self%/*}/../sesh/sesh.toml}" "$HOME/external/sesh.toml" "$HOME/external/sesh-created.toml")

# toml_without FILE NAME: FILE minus the [[session]] called NAME (comments after it stay); exit 1 if it has none
toml_without() {
    awk -v want="$2" '
        function flush(   i, last) {
            if (hit) { found = 1; last = 0
                for (i = 1; i <= n; i++) if (buf[i] !~ /^[[:space:]]*(#.*)?$/) last = i
                for (i = last + 1; i <= n; i++) print buf[i]
            } else for (i = 1; i <= n; i++) print buf[i]
            n = 0; hit = 0; insess = 0 }
        /^[[:space:]]*\[/ { flush(); insess = ($0 ~ /^[[:space:]]*\[\[session\]\]/) }
        { buf[++n] = $0 }
        insess && /^[[:space:]]*name[[:space:]]*=/ { v = $0; sub(/^[^"]*"/, "", v); sub(/".*$/, "", v); if (v == want) hit = 1 }
        END { flush(); exit !found }' "$1"
}

# saved_path KIND NAME PATH: the folder behind a row (a live row carries a session id instead, so look its name up)
saved_path() {
    if [ "$1" != live ]; then norm_path "$3"; return; fi
    local p
    p=$(awk -F'\t' -v n="$2" '$2 == n && $3 != "" { print $3; exit }' "$ROWS" 2>/dev/null)
    [ -n "$p" ] || { p="$(jira_base)/$2"; [ -d "$p" ] || p=""; }
    norm_path "$p"
}

# zoxide_under PATH: zoxide's entries for that row. Subfolders only when they fold into it (~/src/<repo>…), so ~/src never takes every repo along
zoxide_under() {
    local p=$1 deep=0
    [ -n "$p" ] && [ "$p" != / ] && [ "$p" != "$HOME" ] || return 0
    [ "$(printf '%s/x\n' "$p" | fold_roots)" = "$p" ] && deep=1
    zoxide query -la 2>/dev/null | awk -v n="$p" -v deep=$deep '$0 == n || (deep && index($0, n "/") == 1)'
}

# hide KEY…: "KIND<tab>NAME or PATH" lines prefix+w leaves out (and sync_jira does not add again); prefix+n on it undoes that
hide() {
    local k
    mkdir -p "${DISMISSED%/*}"
    for k; do grep -qxF -- "$k" "$DISMISSED" 2>/dev/null || printf '%s\n' "$k" >>"$DISMISSED"; done
}

# forget KIND NAME PATH: out of zoxide and the sesh TOMLs, and kept out. Never deletes a folder.
forget() {
    local name=$2 path f z tmp
    path=$(saved_path "$@")
    while IFS= read -r z; do [ -n "$z" ] && zoxide remove "$z" >/dev/null 2>&1; done < <(zoxide_under "$path")
    if [ "$1" != dir ]; then
        tmp=$(mktemp)
        for f in "${SESH_TOMLS[@]}"; do   # cat, not mv: sesh.toml is a symlink
            [ -f "$f" ] && toml_without "$f" "$name" >"$tmp" && cat "$tmp" >"$f"
        done
        rm -f "$tmp"
        hide "open	$name"
    fi
    [ -n "$path" ] && [ "$path" != "$HOME" ] && hide "dir	$path"
    say "forget $1: $name ($path)"
}

# saved_in KIND NAME PATH: where the row is saved, for the ^d question: "~/external/sesh-created.toml + zoxide"; empty = nowhere
saved_in() {
    local path f what=""
    path=$(saved_path "$@")
    if [ "$1" != dir ]; then
        for f in "${SESH_TOMLS[@]}"; do
            [ -f "$f" ] && toml_without "$f" "$2" >/dev/null && f=$(realpath "$f") && what+="${what:+ + }${f/#"$HOME"/$TILDE}"
        done
    fi
    [ -n "$(zoxide_under "$path")" ] && what+="${what:+ + }zoxide"
    printf '%s\n' "$what"
}

# ask_dismiss KIND NAME PATH: the ^d question; prints close | dismiss | remove, or nothing (cancel, esc)
ask_dismiss() {
    local kind=$1 name=$2 path in rows=""
    path=$(saved_path "$@"); in=$(saved_in "$@")
    if [ "$kind" = live ]; then
        rows+="close	Close             ${D}ends what runs in it${in:+; stays in the list}${N}"$'\n'
        [ -n "$in" ] && rows+="remove	Close and remove  ${D}and delete from $in${N}"$'\n'
    else
        rows+="dismiss	Dismiss           ${D}hide it; prefix+n brings it back${N}"$'\n'
        [ -n "$in" ] && rows+="remove	Remove            ${D}delete from $in${N}"$'\n'
    fi
    rows+="	Cancel"
    local title='  Remove Session'; [ "$kind" = live ] && title='  Close Session'
    titled "$title" --delimiter=$'\t' --with-nth=2 --wrap --prompt="$name ❯ " --footer="${path:+${path/#"$HOME"/$TILDE} · }the folder is never deleted" \
        --bind 'ctrl-n:down,ctrl-p:up' <<<"$rows" | cut -f1
}

# dismiss KIND NAME PATH [MENU]: ctrl+d in prefix+w. The session closes last: the popup may be living in it.
dismiss_entry() {
    local kind=${1:-} name=${2:-} path=${3:-} menu=${4:-} f act
    [ -n "$kind" ] || return 0
    act=$(ask_dismiss "$kind" "$name" "$path")
    case "$act" in
        remove) forget "$kind" "$name" "$path" ;;
        dismiss) if [ "$kind" = dir ]; then hide "dir	$(norm_path "$path")"; else hide "open	$name"; fi ;;
        close) ;;
        *) return 0 ;;
    esac
    for f in "$ROWS" "$menu"; do
        [ -n "$f" ] && [ -f "$f" ] || continue
        awk -F'\t' -v k="$kind" -v n="$name" -v p="$path" '!($1 == k && $2 == n && $3 == p)' "$f" >"$f.$$" && mv -f "$f.$$" "$f"
    done
    say "$act $kind: $name ($path)"
    [ "$kind" = live ] && [ -n "$path" ] && rex session kill "$path" >/dev/null 2>&1
    return 0
}

# is_path INPUT: true if INPUT is a file path (contains / or is ~ / . / ..) rather than a plain session name
is_path() { [[ $1 == */* || $1 == "~" || $1 == "." || $1 == ".." ]]; }

# expand_path INPUT: resolve a path as-is (existing or new), or a plain name under ~/jira (jira_base)
expand_path() {
    local p=$1
    while [[ $p == ?*/ ]]; do p=${p%/}; done
    case $p in
        "~")           printf '%s\n' "$HOME" ;;
        "~"/*)         printf '%s\n' "$HOME/${p:2}" ;;
        /*)            printf '%s\n' "$p" ;;
        .|..|./*|../*) printf '%s\n' "$PWD/$p" ;;
        */*)           if [ -e "$PWD/${p%%/*}" ] && [ "$PWD" != "$HOME" ]; then printf '%s\n' "$PWD/$p"; else printf '%s\n' "$HOME/$p"; fi ;;
        *)             printf '%s\n' "$(jira_base)/$p" ;;
    esac
}

# keep_popup: from here on clicking away no longer closes this popup (popups.lua goes by its label); closing it would kill half-made worktrees
keep_popup() { [ -z "${REX_BLOCK:-}" ] || rex do -e 'rex.session.set_block_label{ block_id = rex.block_id, label = "creating session" }' >/dev/null 2>&1 || true; }

# new CLIENT NAME [REPO…]: file path (existing or new dir) as-is; plain name -> ~/jira/NAME (with Twigly worktrees when REPOs are given)
new_session() {
    local client=$1 input=$2 path name dir
    shift 2
    path=$(expand_path "$input")
    name="${path##*/}"; [ -n "$name" ] || name="root"
    say "---- new $input -> $path ${*:-}"
    if [ ! -d "$path" ]; then
        if (($#)) && [ "${path%/*}" = "$(jira_base)" ]; then
            dir=$("$WT" "$name" "$@" 2>>"$log" | tail -1)
            [ -d "$dir" ] && path=$dir || say "worktrees failed (see above): plain folder"
        fi
        mkdir -p "$path" || fail "can't create $path"
    fi
    case $path in /tmp/*|/private/tmp/*|"$HOME/tmp/"*) open_entry "$client" "$name" "$path"; return ;; esac   # throwaway: not saved anywhere
    zoxide add "$path" 2>/dev/null
    undismiss "$name" "$path"
    # remember it for prefix+w unless sesh already knows the name
    sesh list -c 2>/dev/null | grep -qxF -- "$name" ||
        printf '\n[[session]]\nname = "%s"\npath = "%s"\n' "$name" "${path/#"$HOME"/\~}" >>"$HOME/external/sesh-created.toml"
    open_entry "$client" "$name" "$path"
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

# default_name: the name for an empty ⏎: new-session-default pattern (strftime, default %Y_%m_%d) + _{a-z}, free in ~/jira and ~/tmp
default_name() {
    local base pat first c name n=27
    base=$(jira_base); pat=$(toml "$settings" new-session-default); pat=${pat:-%Y_%m_%d}
    first=$(date "+$pat")
    for c in {a..z}; do
        name="${first}_${c}"
        [ -e "$base/$name" ] || [ -e "$HOME/tmp/$name" ] || { echo "$name"; return; }
    done
    while [ -e "$base/${first}_${n}" ] || [ -e "$HOME/tmp/${first}_${n}" ]; do n=$((n + 1)); done
    echo "${first}_${n}"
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

# zoxide_sesh QUERY: deduplicated zoxide + sesh dirs matching QUERY as "PATH/<tab>KIND"
zoxide_sesh() {
    local q=$1 H=$HOME
    { zoxide query -l 2>/dev/null | head -300 | fold_roots | sed "s#^$H#~#; s#/*\$##" | awk 'length { printf "%s/\tzoxide\n", $0 }' | filt "$q" | head -8
      sed -nE 's/^[[:space:]]*path[[:space:]]*=[[:space:]]*"(.*)"/\1/p' "${self%/*}/../sesh/sesh.toml" "$H/external/sesh.toml" "$H/external/sesh-created.toml" 2>/dev/null |
          sed "s#^$H#~#; s#/*\$##" | awk 'length { printf "%s/\tsesh\n", $0 }' | filt "$q" | head -8
    } | awk -F'\t' '!seen[$1]++'
}

# camel WORDS [MAX]: "Fix the login page" -> fixTheLoginPage (first MAX words)
camel() {
    local w out="" n=0 words
    read -ra words <<<"${1//[^[:alnum:]]/ }"
    for w in ${words[@]+"${words[@]}"}; do
        if [ -n "$out" ]; then out+=${w^}; elif [[ $w =~ ^[A-Z0-9]+$ ]]; then out=$w; else out=${w,}; fi
        n=$((n + 1)); [ "$n" -ge "${2:-99}" ] && break
    done
    printf '%s' "$out"
}

# folder_name TYPED: "apple-1732 fix login page" -> APPLE-1732-fixLoginPage (upper case when that project is known from a ticket or folder);
# anything else as typed, spaces become "-"
TICKET_RE='^([A-Za-z][A-Za-z0-9]*)-([0-9]+)([-_ ].*)?$'
folder_name() {
    local q=$1 key rest base
    while [[ $q == *[-_\ ] ]]; do q=${q%?}; done
    if [[ $q =~ $TICKET_RE ]]; then
        key=${BASH_REMATCH[1]} rest=${BASH_REMATCH[3]} base=$(jira_base)
        if [[ $key != "${key^^}" ]] && { tickets | grep -q "^${key^^}-" || compgen -G "$base/${key^^}-[0-9]*" >/dev/null; }; then key=${key^^}; fi
        while [[ $rest == [-_\ ]* ]]; do rest=${rest#?}; done
        [[ $rest == *" "* ]] && rest=$(camel "$rest")
        printf '%s' "$key-${BASH_REMATCH[2]}${rest:+-$rest}"
    else printf '%s' "${q// /-}"; fi
}

# near PART: stdin paths whose last folder starts with PART, then (3+ letters only) those with PART inside it; any case
near() {
    awk -F'\t' -v q="$(lower "$1")" '{ v = tolower($1); sub(/\/+$/, "", v); sub(/.*\//, "", v); i = index(v, q)
        if (q == "" || i == 1) print; else if (i && length(q) > 2) r[++n] = $0 } END { for (i = 1; i <= n; i++) print r[i] }'
}

# suggest QUERY: rows "KIND<tab>FOLDER<tab>SHOWN<tab>COMPLETION<tab>QUERY"; ⏎ uses FOLDER of the highlighted row, tab types COMPLETION.
# Folders dismissed in prefix+w are left out unless typed in full. ~/jira/NAME = NAME without the ~/tmp row; ~/NAME = what completes it, then NAME.
# KIND = new | exists. A name: only places to make it (~/jira/NAME, ~/tmp/<date>-NAME, tickets). A path: itself and what completes it.
suggest() {
    local q=$1
    suggest_rows "$q" | LC_ALL=en_US.UTF-8 awk -F'\t' -v q="$q" -v B=$'\033[1;38;2;192;202;245m' -v D=$'\033[38;2;169;177;214m' -v N="$N" '
        { k = $2; sub(/\/+$/, "", k); if (seen[k]++) next; n++; kind[n] = $1; val[n] = $2; tag[n] = $3; comp[n] = $4
          show[n] = length($2) > 52 ? substr($2, 1, 16) "…" substr($2, length($2) - 34) : $2; if (length(show[n]) > w) w = length(show[n]) }   # long: middle cut, so the tags stay lined up
        END { for (i = 1; i <= n; i++) { pad = ""; while (length(show[i] pad) < w) pad = pad " "
              printf "%s\t%s\t%s%s%s  %s%s%s\t%s\t%s\n", kind[i], val[i], B, show[i] pad, N, D, tag[i], N, comp[i], q } }'
}

suggest_rows() {
    local q=$1 base b name line title dir part fsdir disp target key pre="" tmp=1 H=$HOME; local -A gone=()
    base=$(jira_base); b=${base/#"$H"/$TILDE}
    row() { printf '%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4"; }
    while IFS= read -r line; do gone[$line]=1; done < <(cat "$DISMISSED" 2>/dev/null)
    hidden() { [ -n "${gone["dir	$1"]:-}" ] || { [ "${1%/*}" = "$base" ] && [ -n "${gone["open	${1##*/}"]:-}" ]; }; }   # full path
    old() { hidden "$base/$1" || row exists "$b/$1" exists "$pre$1"; }
    has_folder() { [ -d "$base/$1" ] || compgen -G "$base/$1-*" >/dev/null; }
    from_ticket() { local n; n=$1-$(camel "$2" 6); n=${n%-}; row new "$b/$n" "new, ticket: ${2:0:40}" "$pre$n"; }
    q=${q#"${q%%[![:space:]]*}"}

    if is_path "$q"; then
        case $q in "~"|.|..) q+=/ ;; esac
        target=$(expand_path "$q"); dir=${q%/*}/; part=${q##*/}
        case $dir in
            "~"/*)       fsdir=$H/${dir:2}; disp=$dir ;;
            /*|./*|../*) fsdir=$dir; disp=$dir ;;
            *)           if [ -d "$PWD/$dir" ] && [ "$PWD" != "$H" ]; then fsdir=$PWD/$dir; disp=$dir; else fsdir=$H/$dir; disp="~/$dir"; fi ;;
        esac
        if [ -n "$part" ] && [ "${target%/*}" = "$base" ]; then q=$part pre=$disp tmp=""; fi
    fi
    if is_path "$q"; then
        [ -d "$target" ] && row exists "$disp$part" exists "$disp$part${part:+/}"
        # under ~/jira, ~/tmp and /tmp you mostly make things: the new folder goes first there (~/jira: below), elsewhere what exists does
        [[ ! -e $target && ($target == /tmp/* || $target == "$H/tmp/"*) ]] && row new "$disp$part" new "$disp$part"
        [ -d "$fsdir" ] && (
            shopt -s nullglob; [[ $part == .* ]] && shopt -s dotglob
            for line in "$fsdir"*/; do line=${line%/}; printf '%s\n' "${line##*/}"; done
        ) | sort -f | near "$part" | head -40 | while IFS= read -r line; do
            hidden "$(norm_path "$fsdir")/$line" || row exists "$disp$line" exists "$disp$line/"; done
        zoxide_sesh "$disp$part" | while IFS=$'\t' read -r line _; do
            [ -d "${line/#\~/$H}" ] && ! hidden "$(norm_path "$line")" && row exists "${line%/}" exists "$line"; done
        if [ "$fsdir" = "$H/" ] && [ -n "$part" ] && [ ! -e "$target" ]; then   # ~/NAME: maybe just NAME was meant
            name=$(folder_name "$part"); line="tmp/$(date +%Y_%m_%d)-$name"
            if [ -d "$base/$name" ]; then row exists "$b/$name" exists "$b/$name"; else row new "$b/$name" new "$b/$name"; fi
            [ -d "$H/$line" ] || row new "~/$line" "new, temporary" "~/$line"
        fi
        [ -e "$target" ] || row new "$disp$part" new "$disp$part"
        return 0
    fi

    if [ -z "$q" ]; then
        name=$(default_name); row new "$b/$name" "new, default" "$name"
        row new "~/tmp/$name" "new, temporary" "~/tmp/$name"
        tickets | while IFS=$'\t' read -r key title; do has_folder "$key" || from_ticket "$key" "$title"; done | head -15
        return 0
    fi
    name=$(folder_name "$q")
    if [[ $name =~ ^[A-Za-z][A-Za-z0-9]*-[0-9]+$ ]]; then   # just the ticket: its folder if there is one, else name it after the title
        ls -1tp "$base" 2>/dev/null | sed -n 's#/$##p' | grep -E "^$name(-|\$)" | while IFS= read -r line; do old "$line"; done
        has_folder "$name" || tickets | awk -F'\t' -v k="$name" '$1 == k' | while IFS=$'\t' read -r key title; do from_ticket "$key" "$title"; done
    fi
    if [ -d "$base/$name" ]; then row exists "$b/$name" exists "$pre$name"; else row new "$b/$name" new "$pre$name"; fi
    line="tmp/$(date +%Y_%m_%d)-$name"
    if [ -z "$tmp" ]; then :
    elif [ -d "$H/$line" ]; then row exists "~/$line" "exists, temporary" "~/$line"; else row new "~/$line" "new, temporary" "~/$line"; fi
    tickets | filt "$q" | while IFS=$'\t' read -r key title; do has_folder "$key" || from_ticket "$key" "$title"; done | head -15
    [ -z "$tmp" ] && ls -1tp "$base" 2>/dev/null | sed -n 's#/$##p' | near "$q" | head -15 | while IFS= read -r line; do old "$line"; done   # ~/jira/P typed: complete it
    return 0
}

# resolve QUERY FOLDER ROWQUERY: the folder ⏎ takes: the highlighted one, or (typed faster than the list reloads) the first for QUERY
resolve() {
    local out=$2
    [ -n "$out" ] && [ "$1" = "${3:-}" ] || out=$(suggest "$1" | head -1 | cut -f2)
    while [[ $out == ?*/ ]]; do out=${out%/}; done
    printf '%s\n' "$out"
}

# repo_marks MARK: Twigly's repos as "MARK name MARK name", cut to one line (+N more); what worktrees get made for
repo_marks() {
    local n line="" left=60 more=0 names=()
    mapfile -t names < <(sed -nE 's/^name = "(.*)"/\1/p' "$HOME/external/twigly.toml" 2>/dev/null)
    ((${#names[@]})) || { printf 'no repos in ~/external/twigly.toml'; return; }
    for n in "${names[@]}"; do
        if ((more || left < ${#n} + 3)); then more=$((more + 1)); else line+="$1 $n "; left=$((left - ${#n} - 3)); fi
    done
    ((more)) && line+="+$more more "
    printf '%s' "${line% }"
}

# new_header [FOLDER]: always 2 lines (the popup is sized for them), key first: worktrees + their repos for the highlighted FOLDER, then tab
new_header() {
    local base st wt target B=$'\033[1m' Y=$'\033[33m' src=''
    base=$(jira_base)
    st=$("$WT" --state 2>/dev/null)
    [[ $st == *" env" ]] && src=', set by env'
    case ${st:-ask} in
        on*)  wt="${B}${G}ON${N}   ${G}$(repo_marks ✓)${N}${D}$src${N}" ;;
        off*) wt="${B}${R}OFF${N}  ${D}$(repo_marks ·)$src${N}" ;;
        *)    wt="${B}${Y}ASK${N}  ${D}$(repo_marks ·)${N}" ;;
    esac
    if [ -n "${1:-}" ]; then
        target=$(expand_path "$1")
        if [ -d "$target" ]; then wt="${R}not used: this folder exists${N}"
        elif [ "${target%/*}" != "$base" ]; then wt="${R}not used outside ${base/#"$HOME"/$TILDE}${N}"; fi
    fi
    printf '^t  worktrees %s\n⇥   complete  %sempty = sessions%s' "$wt" "$D" "$N"
}

# new_size: "COLS ROWS" prefix+n needs for its empty-box list and header, saved for the next open (init.lua reads it)
NEW_SIZE="$HOME/Library/Caches/dotfiles/new-size.txt"
new_size() {
    local list cols rows
    list=$(suggest '' | cut -f3)
    rows=$(grep -c . <<<"$list"); ((rows < 6)) && rows=6   # room for suggestions while typing
    cols=$({ printf '%072d\n' 0; printf '%s\n' "$list"; new_header; echo; } | sed $'s/\033\\[[0-9;]*m//g' | LC_ALL=en_US.UTF-8 awk '{ if (length > m) m = length } END { print m }')
    mkdir -p "${NEW_SIZE%/*}"
    printf '%s %s\n' "$cols" "$((rows + 1))" >"$NEW_SIZE.$$" && mv -f "$NEW_SIZE.$$" "$NEW_SIZE"   # + 1 more header line
    cat "$NEW_SIZE"
}

fzfq() { FZF_DEFAULT_OPTS= FZF_DEFAULT_OPTS_FILE="${BASH_SOURCE[0]%/*}/popup.fzfrc" fzf --ansi --no-sort "$@"; }
# glass PROW: the fzf bind drawing popup-bg.sh behind a screen whose prompt is on text row PROW (0 = no prompt)
glass() { printf "start,resize:execute-silent('%s' '%s/popup-bg.sh' %s)" "$BASH" "$(cd "${BASH_SOURCE[0]%/*}" && pwd)" "$1"; }
# titled TITLE FZF-ARGS…: fzfq with a title line on top, like prefix+w/a (init.lua MENU_SH); icons are Nerd Font glyphs
titled() { local t=$1; shift; fzfq --header="$t"$'\n ' --bind "$(glass 3)" "$@"; }
# heading TITLE FZF-ARGS…: titled, or no title line when TITLE is empty
heading() { local t=$1; shift; if [ -n "$t" ]; then titled "$t" "$@"; else fzfq --bind "$(glass 1)" "$@"; fi; }

# pick_repos NAME: branch name (editable, starts as NAME) + which repos get a worktree, all ticked (space); enter prints the
# branch then the ticked repos (none ticked = nothing: plain folder), esc = exit 130
pick_repos() {
    sed -n 's/^path = "\(.*\)"/\1/p' "$HOME/external/twigly.toml" | titled 'New Session + Worktrees' --multi --marker='✓ ' \
        --disabled --print-query --query="$1" --prompt=$' \xee\x82\xa0 ' --footer="$REPOS_KEYS" \
        --bind 'load:select-all,space:toggle,tab:ignore,btab:ignore,ctrl-n:down,ctrl-p:up' \
        --bind 'ctrl-k:kill-line,ctrl-a:beginning-of-line,ctrl-e:end-of-line,ctrl-u:unix-line-discard,ctrl-w:backward-kill-word,ctrl-h:backward-delete-char,alt-b:backward-word,alt-f:forward-word' \
        --bind "change:transform-footer(echo '$REPOS_KEYS')" \
        --bind 'enter:transform:if [ "$FZF_SELECT_COUNT" = 0 ]; then echo "become(true)"; elif [ -z "$FZF_QUERY" ] || git check-ref-format --branch "$FZF_QUERY" >/dev/null 2>&1; then echo accept; else printf "change-footer(\033[38;2;255;143;163mnot a valid branch name\033[0m)"; fi'
}
REPOS_KEYS='space on/off · ⏎ create'

# newprompt CLIENT [SOCK] [NEXT PREV] [TITLE, empty = the Rex pane header names it]: tab on an empty box = action NEXT (else complete), shift+tab = PREV; name (fzf as a line editor + suggestions) -> worktrees y/n -> repos -> new_session
newprompt() {
    local client=$1 sock=${2:-} next=${3:-pick_session} prev=${4:-pick_agent} title=${5-'New Session'} out rc q sel input target state yes branch="" repos=() r base fzf_extra=()
    if [ -n "$sock" ]; then
        mkdir -p -m 700 "${sock%/*}" 2>/dev/null || true
        rm -f "$sock"
        trap 'rm -f "$sock"' EXIT
        fzf_extra+=(--listen-unsafe="$sock")
    fi
    export NEW_BASE; NEW_BASE=$(jira_base); base=$NEW_BASE
    local go="(trap '' HUP; exec rex do %s client='$client' from='${REX_BLOCK:-}') >/dev/null 2>&1 &"
    out=$(suggest '' | heading "$title" "${fzf_extra[@]}" --disabled --print-query --delimiter=$'\t' --with-nth=3 \
        --ghost='APPLE-1732-taskName, any name, or a path' --footer="$(new_header)" \
        --bind 'ctrl-n:down,ctrl-p:up,ctrl-k:kill-line,ctrl-a:beginning-of-line,ctrl-e:end-of-line' \
        --bind 'ctrl-u:unix-line-discard,ctrl-w:backward-kill-word,ctrl-h:backward-delete-char,alt-b:backward-word,alt-f:forward-word' \
        --bind "change:reload('$self' --suggest {q})+first" \
        --bind "focus:bg-transform-footer('$self' --header {2})" --bind "result:bg-transform-footer('$self' --header {2})" \
        --bind "tab:transform:if [ -z \"\$FZF_QUERY\" ]; then ${go/\%s/$next} elif [ \"\$FZF_QUERY\" = {4} ]; then echo down; else echo 'trigger(ctrl-y)'; fi" \
        --bind "btab:execute-silent:${go/\%s/$prev}" \
        --bind "esc,ctrl-c,ctrl-g,ctrl-q:execute-silent(rex do close_popups)+abort" \
        --bind "ctrl-y:transform-query(printf %s {4})+reload('$self' --suggest {q})+first" \
        --bind "ctrl-t:execute-silent('$self' --wt-flip)+transform-footer('$self' --header {2})")
    rc=$?
    rex do close_popups keep="${REX_BLOCK:-}" >/dev/null 2>&1 || true   # prefix+w / a, drawn behind this one
    if [ "$rc" -ge 2 ]; then   # 130 = esc/^c; anything else is an error: keep the popup up to read it
        say "prompt: fzf exit $rc"
        [ "$rc" = 130 ] || fail "new session prompt: fzf failed (exit $rc, $(fzf --version 2>&1))"
        exit 0
    fi
    { IFS= read -r q; IFS= read -r sel; } <<<"$out"
    input=$(resolve "$q" "$(cut -f2 <<<"$sel")" "$(cut -f5 <<<"$sel")")
    target=$(expand_path "$input")
    say "prompt: query='$q' -> $input ($target)"
    if [ -d "$target" ] || [ "${target%/*}" != "$base" ]; then   # exists, or not directly under ~/jira: no worktrees
        keep_popup; new_session "$client" "$input"; return
    fi
    state=$("$WT" --state)
    if [ "$state" = ask ]; then
        yes=$(printf 'true\tYes, worktrees\nfalse\tNo, plain folder\n' | titled '  New Session + Worktrees' --delimiter=$'\t' --with-nth=2 --prompt='worktrees? ' \
            --footer='saved; ^t in the name prompt flips it' \
            --bind 'ctrl-n:down,ctrl-p:up' | cut -f1) || exit 0
        [ -n "$yes" ] || exit 0
        "$WT" --set "$yes"; state=$([ "$yes" = true ] && echo on || echo off)
    fi
    if [[ $state == on* ]] && grep -qs '^path = ' "$HOME/external/twigly.toml"; then
        out=$(pick_repos "${input##*/}") || exit 0
        { IFS= read -r branch; while IFS= read -r r; do [ -n "$r" ] && repos+=("$r"); done; } <<<"$out"
        export WORKTREE_BRANCH=$branch   # empty = the folder name
    fi
    keep_popup
    new_session "$client" "$input" ${repos[@]+"${repos[@]}"}
}

case "${1:-}" in
    --refresh) refresh; exit ;;
    --dismiss) shift; dismiss_entry "$@"; exit ;;
    --forget) shift; forget "$@"; exit ;;
    --rows) rows; exit ;;
    --sync-jira) sync_jira; exit ;;
    --open) shift; open_entry "$@"; exit ;;
    --new) shift; new_session "$@"; exit ;;
    --newprompt) shift; newprompt "$@"; exit ;;
    --suggest) suggest "${2:-}"; exit ;;
    --default-name) default_name; exit ;;
    --resolve) shift; resolve "$@"; exit ;;
    --expand-path) expand_path "${2:-}"; exit ;;
    --pick-repos) pick_repos "${2:-}"; exit ;;
    --new-size) new_size; exit ;;
    --header) new_header "${2:-}"; exit ;;
    --wt-flip) if "$WT" --state | grep -q '^on'; then "$WT" --set false; else "$WT" --set true; fi; exit ;;
    -h|--help) sed -n '2,17p' "$self"; exit ;;
esac
fail "unknown argument: ${1:-none} (--help)"
