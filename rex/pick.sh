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
#   pick.sh --suggest QUERY | --default-name | --resolve KEY QUERY KIND VALUE SHOWN | --expand-path INPUT   (rex/test_newsession.sh)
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
    rows+="	Cancel            ${D}esc${N}"
    fzfq --delimiter=$'\t' --with-nth=2 --wrap --prompt="$name ❯ " --header="${path:+${path/#"$HOME"/$TILDE} · }the folder is never deleted" \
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
        if ! is_path "$input" && (($#)); then
            dir=$("$WT" "$name" "$@" 2>>"$log" | tail -1)
            [ -d "$dir" ] && path=$dir || say "worktrees failed (see above): plain folder"
        fi
        mkdir -p "$path" || fail "can't create $path"
    fi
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

# default_name: the name for an empty ⏎: new-session-default pattern (strftime, default %Y_%m_%d) + _{a-z}
default_name() {
    local base pat first c name n=27
    base=$(jira_base); pat=$(toml "$settings" new-session-default); pat=${pat:-%Y_%m_%d}
    first=$(date "+$pat")
    for c in {a..z}; do
        name="${first}_${c}"
        [ -e "$base/$name" ] || { echo "$name"; return; }
    done
    while [ -e "$base/${first}_${n}" ]; do n=$((n + 1)); done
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

# folder_tag NAME: how the prompt describes a ~/jira folder that is already there
folder_tag() { if grep -qxF -e "open	$1" -e "dir	$2/$1" "$DISMISSED" 2>/dev/null; then echo "exists, hidden in prefix+w"; else echo "exists"; fi; }

# prefix+n is for new things: an empty box offers only the default name and tickets without a folder; what exists shows up once you type.
# suggest QUERY: rows "KIND<tab>VALUE<tab>SHOWN" for the prompt, best first (kinds: default jira ticket dir zoxide sesh newdir)
suggest() {
    local q=$1 base line part dir fsdir disp H=$HOME qn target
    base=$(jira_base)
    srow() { printf '%s\t%s\t  %s %s%s%s\n' "$1" "$2" "$3" "$D" "$4" "$N"; }
    if is_path "$q"; then
        case $q in
            "~") srow dir "~/" "~/" "home" ;;
            ".") srow dir "./" "./" "here"; srow dir "../" "../" "parent" ;;
            "..") srow dir "../" "../" "parent" ;;
        esac
        if [[ $q == */* ]]; then   # live completion: children of the folder typed so far (including symlinks, prefix then substring)
            dir=${q%/*}/; part=${q##*/}
            case $dir in
                "~"/*)         fsdir=$H/${dir:2}; disp=$dir ;;
                /*|./*|../*)   fsdir=$dir; disp=$dir ;;
                *)             if [ -d "$PWD/$dir" ] && [ "$PWD" != "$H" ]; then fsdir=$PWD/$dir; disp=$dir; else fsdir=$H/$dir; disp="~/$dir"; fi ;;
            esac
            if [ -d "$fsdir" ]; then
                (
                    shopt -s nullglob
                    [[ $part == .* ]] && shopt -s dotglob
                    for d in "$fsdir"*/; do
                        d=${d%/}; d=${d##*/}
                        [[ $d == "." || $d == ".." ]] && continue
                        printf '%s\n' "$d"
                    done
                ) | sort -f | filt "$part" | head -40 |
                    while IFS= read -r line; do srow dir "$disp$line/" "$disp$line/" "dir"; done
            fi
        fi
        qn=${q/#"$H"/$TILDE}
        [[ $q != [~/.]* ]] && qn="~/$qn"
        zoxide_sesh "$qn" | while IFS=$'\t' read -r line part; do srow "$part" "$line" "$line" "folder"; done
        if [[ $q == */* && -n $part ]]; then
            target=$(expand_path "$q")
            if [ ! -e "$target" ]; then
                line=${target/#"$H"/$TILDE}
                srow newdir "$line" "$line" "new dir"
            fi
        fi
        return 0
    fi
    if [ -z "$q" ]; then
        line=$(default_name); srow default "$line" "$line" "new"
    else
        ls -1tp "$base" 2>/dev/null | sed -n 's#/$#\t#p' | filt "$q" | head -15 |
            while IFS=$'\t' read -r line part; do srow jira "$line" "$line" "$(folder_tag "$line" "$base")"; done
    fi
    tickets | filt "$q" | while IFS=$'\t' read -r line part; do
        [ -d "$base/$line" ] || printf 'ticket\t%s\t  %s  %s %snew, from ticket%s\n' "$line" "$line" "$part" "$D" "$N"; done | head -15
    [ -n "$q" ] && zoxide_sesh "$q" | while IFS=$'\t' read -r line part; do
        [[ $line == "${base/#"$H"/$TILDE}/"* ]] || srow "$part" "$line" "$line" "folder"; done   # ~/jira ones are listed above
    return 0
}

# resolve KEY QUERY KIND VALUE SHOWN: what ⏎ / ⌥⏎ creates. ⌥⏎ = the typed text; ⏎ = the highlighted suggestion when the
# input is empty or starts it (a ticket also matches by title), else the typed text. Nothing at all = the default name.
resolve() {
    local key=$1 q=$2 kind=$3 val=$4 shown=${5:-} out lq lv
    q=${q#"${q%%[![:space:]]*}"}; q=${q%"${q##*[![:space:]]}"}
    lq=$(lower "$q"); lv=$(lower "$val")
    if [ "$key" = alt-enter ] || [ -z "$val" ]; then out=$q
    elif [ -z "$q" ] || [[ $lv == "$lq"* ]] || { [[ $kind == dir || $kind == newdir ]] && [[ $lv == "~/$lq"* ]]; }; then out=$val
    elif [ "$kind" = ticket ] && [[ $(lower "$shown") == *"$lq"* ]]; then out=$val
    else out=$q; fi
    while [[ $out == ?*/ ]]; do out=${out%/}; done
    [ -n "$out" ] || out=$(default_name)
    echo "$out"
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

# new_header QUERY: always 3 lines (the popup is sized for them): key first, then what it does: create, worktrees + their repos, complete
new_header() {
    local q=${1:-} base bdisp st where wt target B=$'\033[1m' Y=$'\033[33m' src=''
    q=${q#"${q%%[![:space:]]*}"}; q=${q%"${q##*[![:space:]]}"}
    base=$(jira_base); bdisp=${base/#"$HOME"/$TILDE}
    where="create  ${D}empty = $bdisp/$(default_name)${N}"
    st=$("$WT" --state 2>/dev/null)
    [[ $st == *" env" ]] && src=', set by env'
    case ${st:-ask} in
        on*)  wt="worktrees ${B}${G}ON${N}   ${G}$(repo_marks ✓)${N}${D}$src${N}" ;;
        off*) wt="worktrees ${B}${R}OFF${N}  ${D}$(repo_marks ·)$src${N}" ;;
        *)    wt="worktrees ${B}${Y}ASK${N}  ${D}$(repo_marks ·)${N}" ;;
    esac
    if [ -n "$q" ] && is_path "$q"; then
        target=$(expand_path "$q")
        if [[ $target != "$base" && $target != "$base/"* ]]; then
            where="create  ${target/#"$HOME"/$TILDE}"; wt="${B}${Y}⚠ worktrees not configured outside $bdisp${N}"
        fi
    fi
    printf '⏎   %s\n^t  %s\n⇥   complete  %sempty = sessions · ⌥⏎ exactly as typed · esc close%s' "$where" "$wt" "$D" "$N"
}

# new_size: "COLS ROWS" prefix+n needs for its empty-box list and header, saved for the next open (init.lua reads it)
NEW_SIZE="$HOME/Library/Caches/dotfiles/new-size.txt"
new_size() {
    local list cols rows
    list=$(suggest '' | cut -f3)
    rows=$(grep -c . <<<"$list"); ((rows < 6)) && rows=6   # room for suggestions while typing
    cols=$({ printf '%s\n' "$list"; new_header; echo; } | sed $'s/\033\\[[0-9;]*m//g' | LC_ALL=en_US.UTF-8 awk '{ if (length > m) m = length } END { print m }')
    mkdir -p "${NEW_SIZE%/*}"
    printf '%s %s\n' "$cols" "$((rows + 2))" >"$NEW_SIZE.$$" && mv -f "$NEW_SIZE.$$" "$NEW_SIZE"   # + 2 more header lines
    cat "$NEW_SIZE"
}

fzfq() { FZF_DEFAULT_OPTS= FZF_DEFAULT_OPTS_FILE=/dev/null fzf --ansi --no-sort --layout=reverse "$@"; }

# newprompt CLIENT [SOCK] [NEXT PREV]: tab on an empty box = action NEXT (else complete), shift+tab = PREV; name (fzf as a line editor + suggestions) -> worktrees y/n -> repos -> new_session
newprompt() {
    local client=$1 sock=${2:-} next=${3:-pick_session} prev=${4:-pick_agent} out rc q key sel kind val shown input target state yes repos=() r base fzf_extra=()
    if [ -n "$sock" ]; then
        mkdir -p -m 700 "${sock%/*}" 2>/dev/null || true
        rm -f "$sock"
        trap 'rm -f "$sock"' EXIT
        fzf_extra+=(--listen-unsafe="$sock")
    fi
    export NEW_BASE; NEW_BASE=$(jira_base); base=$NEW_BASE
    local go="(trap '' HUP; exec rex do %s client='$client' from='${REX_BLOCK:-}') >/dev/null 2>&1 &" complete_bind="transform-query([ -n {2} ] && printf %s {2} || printf %s \"\$FZF_QUERY\")+reload('$self' --suggest {q})+transform-header('$self' --header {q})"
    out=$(suggest '' | fzfq "${fzf_extra[@]}" --disabled --print-query --expect=alt-enter --delimiter=$'\t' --with-nth=3 \
        --prompt='✚ ' --ghost='name (→ ~/jira/) or path (~/…)' --border-label=' new session ' \
        --header="$(new_header)" \
        --bind 'ctrl-n:down,ctrl-p:up,ctrl-k:kill-line,ctrl-a:beginning-of-line,ctrl-e:end-of-line' \
        --bind 'ctrl-u:unix-line-discard,ctrl-w:backward-kill-word,ctrl-h:backward-delete-char,alt-b:backward-word,alt-f:forward-word' \
        --bind "change:reload('$self' --suggest {q})+transform-header('$self' --header {q})" \
        --bind "tab:transform:if [ -n \"\$FZF_QUERY\" ]; then echo 'trigger(ctrl-y)'; else ${go/\%s/$next} fi" \
        --bind "btab:execute-silent:${go/\%s/$prev}" \
        --bind "ctrl-y:$complete_bind" \
        --bind "ctrl-t:execute-silent('$self' --wt-flip)+transform-header('$self' --header {q})")
    rc=$?
    if [ "$rc" -ge 2 ]; then   # 130 = esc/^c; anything else is an error: keep the popup up to read it
        say "prompt: fzf exit $rc"
        [ "$rc" = 130 ] || fail "new session prompt: fzf failed (exit $rc, $(fzf --version 2>&1))"
        exit 0
    fi
    { IFS= read -r q; IFS= read -r key; IFS= read -r sel; } <<<"$out"
    IFS=$'\t' read -r kind val shown <<<"$sel"
    input=$(resolve "$key" "$q" "$kind" "$val" "$shown")
    target=$(expand_path "$input")
    say "prompt: query='$q' key='$key' pick='$val' -> $input ($target)"
    if [ -d "$target" ] || is_path "$input"; then   # existing dir or explicit path (existing or new): open/create directly
        keep_popup; new_session "$client" "$input"; return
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
    --new-size) new_size; exit ;;
    --header) new_header "${2:-}"; exit ;;
    --wt-flip) if "$WT" --state | grep -q '^on'; then "$WT" --set false; else "$WT" --set true; fi; exit ;;
    -h|--help) sed -n '2,17p' "$self"; exit ;;
esac
fail "unknown argument: ${1:-none} (--help)"
