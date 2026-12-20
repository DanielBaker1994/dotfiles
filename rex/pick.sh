#!/usr/bin/env bash
# pick.sh: what Rex prefix+w/n/a need outside init.lua.
#   pick.sh --refresh                 sync ~/jira into zoxide + ~/external/sesh-created.toml and save prefix+w's rows (--rows prints them)
#   pick.sh --dismiss KIND NAME PATH  prefix+w "Close / dismiss…": kill a live session, hide a saved/ssh/zoxide row
#   pick.sh --sync-jira               add every ~/jira/* folder to zoxide and ~/external/sesh-created.toml (idempotent)
#   pick.sh --open CLIENT NAME PATH [CMD]   show the session NAME, creating it in PATH (running CMD) if not live
#   pick.sh --new CLIENT NAME [REPO…] existing/new path as-is, or ~/jira/NAME (Twigly worktrees with REPOs), open it
#   pick.sh --suggest | --default-name | --expand-path INPUT   prefix+n rows / empty-name default / where NAME goes (rex/test_newsession.sh)
# prefix+w also lists the ssh hosts of ~/external/rex/ssh-hosts.toml (rex/rexssh.py).
# Showing a session = `rex -C CLIENT do session.select` (Rex Settings > General > Remote Control on; setup.sh checks it).
# prefix+n settings (~/external/dotfiles.toml): worktree_on_create, new-session-default (strftime pattern, default %Y_%m_%d + _{a-z}).
# Bansho tickets: any *jira*/*ticket*/*issue* *.json under ~/.config/bansho (or $BANSHO_DIR) holding objects with a Jira "key" + "summary".
# Log: ~/Library/Logs/dotfiles/rex-pick.log
set -uo pipefail
# Rex runs it without a login shell, where `env bash` is macOS's bash 3.2: use Homebrew's
((BASH_VERSINFO[0] >= 5)) || for b in /opt/homebrew/bin/bash /usr/local/bin/bash; do [ -x "$b" ] && exec "$b" "$0" "$@"; done
REX_DIR="$HOME/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS"
export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH:$REX_DIR"
self="${BASH_SOURCE[0]}"
log="$HOME/Library/Logs/dotfiles/rex-pick.log"
mkdir -p "${log%/*}"
say() { printf '%s %s\n' "$(date '+%FT%T')" "$*" >>"$log"; }
D=$'\033[2m' R=$'\033[31m' N=$'\033[0m'

# fail MSG: log it; on a terminal also show it until a key is pressed
fail() {
    say "ERROR $*"
    [ -t 1 ] && { printf '\n%s%s%s\n%s(log: %s; any key closes)%s' "$R" "$*" "$N" "$D" "${log/#"$HOME"/\~}" "$N"; read -rsn1; }
    exit 1
}

# mru_touch NAME: bump session label to top of ~/Library/Caches/dotfiles/session-mru.txt
mru_touch() {
    local name=${1:-} mru="$HOME/Library/Caches/dotfiles/session-mru.txt"
    [ -n "$name" ] || return 0
    mkdir -p "${mru%/*}"
    { printf '%s\n' "$name"; [ -f "$mru" ] && grep -Fxv "$name" "$mru" | head -n 199; } >"$mru.$$" && mv -f "$mru.$$" "$mru"
}

# show CLIENT SESSION_ID [NAME]: make the app show that session
show() {
    local out label=${3:-}
    [ -n "$label" ] || label=$(rex ls --json 2>/dev/null | jq -r --arg id "$2" '[.sessions[] | select(.session_id == $id)][0].label // empty')
    mru_touch "$label"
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
    show "$client" "$id" "$name"
}

# fold_roots: stdin paths -> stdout, each folded to its top folder (~/.dotfiles, ~/src/<repo>, <jira_base>/<name>), first hit wins
fold_roots() {
    awk -v H="$HOME" -v B="$(jira_base)" '
        function root(p, pre,   r) { r = substr(p, length(pre) + 2); sub(/\/.*/, "", r); return r == "" ? "" : pre "/" r }
        { p = $0; sub(/\/+$/, "", p); if (p == "") next; r = p
          if (p == H "/.dotfiles" || index(p, H "/.dotfiles/") == 1) r = H "/.dotfiles"
          else if (index(p, H "/src/") == 1) r = root(p, H "/src")
          else if (index(p, B "/") == 1) r = root(p, B)
          if (r != "" && !seen[r]++) print r }'
}

ROWS="$HOME/Library/Caches/dotfiles/pick-rows.tsv"
DISMISSED="$HOME/Library/Caches/dotfiles/pick-dismissed.txt"

# rows: what prefix+w lists besides live sessions, "KIND<tab>NAME<tab>PATH<tab>CMD<tab>DETAIL" (init.lua drops the live names)
# zoxide dirs are folded to their top folder: ~/.dotfiles, ~/src/<repo>, <jira_base>/<name> (other paths unchanged); dismissed rows left out
rows() {
    local tmp base
    base=$(jira_base)
    tmp=$(mktemp -d)
    sesh list -c --json 2>/dev/null | jq -r --arg H "$HOME" --arg B "$base" '(. // [])[] |
        (.Path | sub("^~"; $H) | sub("/+$"; "")) as $norm |
        (if .StartupCommand != "" then .StartupCommand
         elif ($norm | startswith($B + "/")) then ""
         else (.Path | sub("^" + $H; "~")) end) as $detail |
        "open\t\(.Name)\t\(.Path)\t\(.StartupCommand)\t\($detail)"' >"$tmp/sesh" &
    "${self%/*}/rexssh.py" --list 2>/dev/null | awk 'length { printf "ssh\t%s\t\t\tssh\n", $0 }' >"$tmp/ssh" &
    zoxide query -l 2>/dev/null | head -200 | fold_roots | while IFS= read -r p; do
        [[ -d "$p" ]] || continue
        n=${p##*/}; s=${p/#"$HOME"/$TILDE}
        printf 'dir\t%s\t%s\t\t%s\n' "$n" "$p" "$s"
    done >"$tmp/dirs" &
    wait
    # Deduplicate by normalized path (expand ~, drop trailing /): sesh entries come first and win over zoxide dirs
    cat "$tmp/sesh" "$tmp/ssh" "$tmp/dirs" 2>/dev/null | awk -F'\t' -v H="$HOME" -v D="$DISMISSED" '
    BEGIN { while ((getline l < D) > 0) gone[l] = 1 } {
        p = $3
        if (p != "") {
            if (p == "~") p = H
            else if (substr(p, 1, 2) == "~/") p = H substr(p, 2)
            sub(/\/+$/, "", p)
            if (p == "") p = "/"
            if (seen[p]++) next
        }
        if (gone[$1 "\t" ($1 == "dir" ? p : $2)]) next
        print
    }'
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
    local has_zo=0
    command -v zoxide >/dev/null 2>&1 && has_zo=1
    shopt -s nullglob
    for d in "$base"/*/; do
        d=${d%/}; name=${d##*/}
        ((has_zo)) && zoxide add "$d" 2>/dev/null || true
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

# dismiss KIND NAME PATH: prefix+w "Close / dismiss…" — kills live session or removes/hides saved/ssh/zoxide entry
dismiss_entry() {
    local kind=${1:-} name=${2:-} path=${3:-}
    local mru="$HOME/Library/Caches/dotfiles/session-mru.txt"
    local created="$HOME/external/sesh-created.toml"
    [ -n "$kind" ] || return 0
    mkdir -p "${DISMISSED%/*}"
    case "$kind" in
        live)
            [ -n "$path" ] && rex session kill "$path" >/dev/null 2>&1 || true
            say "dismiss live: $name ($path)"
            ;;
        dir)
            local norm=${path/#\~/$HOME}; while [[ $norm == ?*/ ]]; do norm=${norm%/}; done
            # also remove zoxide entries under the folder, or they fold back into the list
            if [ -n "$norm" ]; then
                local z
                while IFS= read -r z; do zoxide remove "$z" >/dev/null 2>&1 || true; done < <(zoxide query -l 2>/dev/null | awk -v n="$norm" '$0 == n || index($0, n "/") == 1')
            fi
            [ -n "$path" ] && zoxide remove "$path" >/dev/null 2>&1 || true
            if [ -n "$norm" ] && ! grep -qxF -- "dir	$norm" "$DISMISSED" 2>/dev/null; then
                printf 'dir\t%s\n' "$norm" >>"$DISMISSED"
            fi
            say "dismiss dir: $path"
            ;;
        open)
            if [ -f "$created" ] && [ -n "$name" ]; then
                awk -v target="name = \"$name\"" '
                    BEGIN { RS=""; ORS="\n\n" }
                    index($0, target) { next }
                    { print }
                ' "$created" >"$created.$$" && mv -f "$created.$$" "$created"
            fi
            if [ -n "$name" ] && ! grep -qxF -- "open	$name" "$DISMISSED" 2>/dev/null; then
                printf 'open\t%s\n' "$name" >>"$DISMISSED"
            fi
            say "dismiss open: $name"
            ;;
        ssh)
            if [ -n "$name" ] && ! grep -qxF -- "ssh	$name" "$DISMISSED" 2>/dev/null; then
                printf 'ssh\t%s\n' "$name" >>"$DISMISSED"
            fi
            say "dismiss ssh: $name"
            ;;
    esac
    if [ -n "$name" ] && [ -f "$mru" ]; then
        { grep -Fxv -- "$name" "$mru" || true; } >"$mru.$$" && mv -f "$mru.$$" "$mru"
    fi
    if [ -f "$ROWS" ]; then
        awk -F'\t' -v k="$kind" -v n="$name" -v p="$path" '!($1 == k && $2 == n && $3 == p)' "$ROWS" >"$ROWS.$$" && mv -f "$ROWS.$$" "$ROWS"
    fi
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
# where new sessions go (Twigly's worktree_base, default ~/jira); NEW_BASE overrides it (tests)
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

# suggest: prefix+n rows "KIND<tab>VALUE<tab>NOTE", best first: default name, ~/jira folders (newest first), open tickets,
# zoxide + sesh folders outside ~/jira (folded, ~-relative); init.lua shows them in rex.ui.pick
suggest() {
    local base H=$HOME
    base=$(jira_base)
    printf 'default\t%s\tdefault\n' "$(default_name)"
    ls -1tp "$base" 2>/dev/null | sed -n 's#/$##p' | head -30 | awk -v b="${base/#"$H"/$TILDE}" '{ printf "jira\t%s\t%s\n", $0, b }'
    tickets | head -40 | awk -F'\t' '{ printf "ticket\t%s\t%s\n", $1, $2 }'
    { zoxide query -l 2>/dev/null | head -300 | fold_roots | awk -v b="$base" 'index($0, b "/") != 1' | head -15 | awk '{ print $0 "\tzoxide" }'
      sed -nE 's/^[[:space:]]*path[[:space:]]*=[[:space:]]*"(.*)"/\1/p' "${self%/*}/../sesh/sesh.toml" "$H/external/sesh.toml" "$H/external/sesh-created.toml" 2>/dev/null |
          sed "s#^~#$H#; s#/*\$##" | awk -v b="$base" 'length && index($0, b "/") != 1' | head -15 | awk '{ print $0 "\tsesh" }'
    } | sed "s#^$H#~#" | awk -F'\t' '!seen[$1]++ { printf "%s\t%s\t%s\n", $2, $1, $2 }'
}

case "${1:-}" in
    --refresh) refresh; exit ;;
    --dismiss) shift; dismiss_entry "$@"; exit ;;
    --rows) rows; exit ;;
    --sync-jira) sync_jira; exit ;;
    --open) shift; open_entry "$@"; exit ;;
    --new) shift; new_session "$@"; exit ;;
    --suggest) suggest; exit ;;
    --default-name) default_name; exit ;;
    --expand-path) expand_path "${2:-}"; exit ;;
    -h|--help) sed -n '2,13p' "$self"; exit ;;
esac
fail "unknown argument: ${1:-none} (--help)"
