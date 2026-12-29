#!/usr/bin/env bash
# test_newsession.sh: prefix+n suggestions, default name and ⏎ rules of rex/pick.sh, in a throwaway $HOME (no Rex needed).
# Usage: rex/test_newsession.sh   (also run by ./setup.sh test)
set -uo pipefail
PICK="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/pick.sh"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
export HOME="$T/home" _ZO_DATA_DIR="$T/zo"; unset NEW_BASE WORKTREE_BASE WORKTREE_ON_CREATE
mkdir -p "$HOME/jira/PAY-1" "$HOME/jira/alpha" "$HOME/external" "$HOME/.config/bansho/jira" "$HOME/work/proj-a" "$HOME/work/proj-b" "$HOME/work/other"
ln -s "$HOME/work/other" "$HOME/work/link-dir"
cat >"$HOME/.config/bansho/jira/tickets.json" <<'J'
{"issues":[{"key":"PAY-1234","fields":{"summary":"Refund flow breaks","status":{"name":"In Progress"}}},
           {"key":"OPS-9","fields":{"summary":"Rotate certs","status":{"name":"Done"}}},
           {"key":"APP-77","fields":{"summary":"Dark mode","status":{"name":"To Do"}}}]}
J
printf '[[session]]\nname = "x"\npath = "%s/work/proj-b"\n' "$HOME" >"$HOME/external/sesh.toml"
command -v zoxide >/dev/null && zoxide add "$HOME/work/proj-a"
fail=0
s() { "$PICK" --suggest "$1"; }
has() { if [[ $2 == *"$3"* ]]; then echo "ok   $1"; else echo "FAIL $1: wanted [$3] in:"; sed 's/^/       /' <<<"$2"; fail=1; fi; }
lacks() { if [[ $2 != *"$3"* ]]; then echo "ok   $1"; else echo "FAIL $1: [$3] must not be in:"; sed 's/^/       /' <<<"$2"; fail=1; fi; }
eq() { if [[ $2 == "$3" ]]; then echo "ok   $1"; else echo "FAIL $1: got [$2] wanted [$3]"; fail=1; fi; }

today=$(date +%Y_%m_%d)
eq "default name" "$("$PICK" --default-name)" "${today}_a"
mkdir "$HOME/jira/${today}_a"; eq "default name taken -> _b" "$("$PICK" --default-name)" "${today}_b"
mkdir "$HOME/jira/${today}_b"; eq "default name taken -> _c" "$("$PICK" --default-name)" "${today}_c"
printf 'new-session-default = "wk%%V"  # pattern\n' >"$HOME/external/dotfiles.toml"
eq "new-session-default pattern" "$("$PICK" --default-name)" "wk$(date +%V)_a"
rm "$HOME/external/dotfiles.toml"

folders() { s "$1" | cut -f2; }
first() { folders "$1" | head -1; }
line() { s "$1" | awk -F'\t' -v v="$2" '$2 == v { gsub(/\033\[[0-9;]*m/, "", $3); sub(/^ *[^ ]+ +/, "", $3); print $1 ": " $3 }'; }
d8=$(date +%Y_%m_%d)
eq "empty box: default folder first" "$(first "")" "~/jira/$("$PICK" --default-name)"
lacks "empty box: no existing folders" "$(s "")" $'exists\t'
has "empty box: open tickets, named after their title" "$(folders "")" "~/jira/APP-77-darkMode"
lacks "done tickets are skipped" "$(s "")" "OPS-9"
eq "a name: ~/jira first, ~/tmp second" "$(folders abcdef)" $'~/jira/abcdef\n~/tmp/'"${d8}-abcdef"
eq "the ~/tmp row says temporary" "$(line abcdef "~/tmp/${d8}-abcdef")" "new: new, temporary"
eq "a ticket name is kept as typed" "$(first APPLE-1732-workRelatedTaskNameHere)" "~/jira/APPLE-1732-workRelatedTaskNameHere"
eq "ticket + words = camelCase" "$(first "APPLE-1732 Fix the login page")" "~/jira/APPLE-1732-fixTheLoginPage"
eq "known project in lower case is upper-cased" "$(first "pay-9 new thing")" "~/jira/PAY-9-newThing"
eq "unknown project keeps its case" "$(first "test-1")" "~/jira/test-1"
eq "spaces in a plain name" "$(first "my idea")" "~/jira/my-idea"
eq "just the ticket: named after its title" "$(first pay-1234)" "~/jira/PAY-1234-refundFlowBreaks"
mkdir "$HOME/jira/PAY-1234-mine"
eq "just the ticket: its folder when there is one" "$(first PAY-1234)" "~/jira/PAY-1234-mine"
lacks "a ticket with a folder is not offered as new" "$(folders "")" "PAY-1234"; rmdir "$HOME/jira/PAY-1234-mine"
has "ticket by title" "$(folders dark)" "~/jira/APP-77-darkMode"
eq "existing folder says so" "$(line PAY-1 "~/jira/PAY-1")" "exists: exists"
mkdir -p "$HOME/Library/Caches/dotfiles"; printf 'open\tPAY-1\n' >"$HOME/Library/Caches/dotfiles/pick-dismissed.txt"
lacks "dismissed folder is not suggested" "$(folders PAY)" "PAY-1"$'\n'; lacks "nor under ~/jira/" "$(folders "~/jira/P")" "~/jira/PAY-1"$'\n'
eq "dismissed folder typed in full still exists" "$(line PAY-1 "~/jira/PAY-1")" "exists: exists"; rm "$HOME/Library/Caches/dotfiles/pick-dismissed.txt"
eq "path: existing matches, then the new folder" "$(folders "~/work/pro")" $'~/work/proj-a\n~/work/proj-b\n~/work/pro'
eq "path: a folder itself comes before what is in it" "$(first "~/work/")" "~/work/"
eq "~/jira/P: that folder, then what completes it" "$(folders "~/jira/PAY" | head -1) $(folders "~/jira/PAY" | grep -x "~/jira/PAY-1")" "~/jira/PAY ~/jira/PAY-1"
lacks "~/jira/P: no ~/tmp row" "$(folders "~/jira/PAY")" "~/tmp/"
eq "jira/P without ~/ is the same" "$(first "jira/PAY")" "~/jira/PAY"
eq "~/jira/ names follow the ticket style too" "$(first "~/jira/pay-9 new thing")" "~/jira/PAY-9-newThing"
eq "tab keeps the ~/jira/ you typed" "$(s "~/jira/zz" | head -1 | cut -f4)" "~/jira/zz"
eq "~/P: offers ~/jira and ~/tmp as well" "$(folders "~/Pq")" "~/jira/Pq"$'\n'"~/tmp/${d8}-Pq"$'\n'"~/Pq"
eq "~/P: what exists goes first" "$(first "~/wor")" "~/work"
lacks "one letter only matches the start of a name" "$(folders "r")" "~/work"
long="APPLE-1732-aVeryLongTaskNameThatWouldNeverFitOnOneLineOfThePopupAtAll"
eq "tags line up, long names too" "$(s "$long" | cut -f3 | sed $'s/\033\\[[0-9;]*m//g' | LC_ALL=en_US.UTF-8 awk '{ print index($0, "  new") }' | sort -u | wc -l | tr -d ' ')" 1
eq "a long name is cut only on screen" "$(first "$long")" "~/jira/$long"
eq "tmp/P is ~/tmp/P" "$(first "tmp/Pq")" "~/tmp/Pq"
has "path substring completion" "$(folders "~/work/oj-a")" "~/work/proj-a"
has "path symlink completion" "$(folders "~/work/link")" "~/work/link-dir"
eq "relative path completion" "$(first "work/pro")" "~/work/proj-a"
has "absolute path completion" "$(folders "$HOME/work/")" "$HOME/work/other"
lacks "a name: no existing folders elsewhere" "$(folders proj-a)" "~/work/proj-a"
lacks "a name: no look-alike ~/jira folders" "$(folders lph)" "~/jira/alpha"
eq "empty box: ~/tmp second" "$(folders "" | sed -n 2p)" "~/tmp/$("$PICK" --default-name)"
n=$("$PICK" --default-name); mkdir -p "$HOME/tmp/$n"; lacks "default name skips one used in ~/tmp" "$("$PICK" --default-name)" "$n"; rm -r "$HOME/tmp"
has "~ alone" "$(folders "~")" "~/work"
eq "no tickets dir -> no error" "$(BANSHO_DIR=$T/none "$PICK" --suggest zz | cut -f2 | head -1)" "~/jira/zz"
eq "tab types the name, or the path with /" "$(s "~/work/proj-a" | head -1 | cut -f4) $(s abc | head -1 | cut -f4)" "~/work/proj-a/ abc"

ep() { "$PICK" --expand-path "$1"; }
eq "expand plain name -> ~/jira" "$(ep 'my-task')" "$HOME/jira/my-task"
eq "expand existing path" "$(ep '~/work/proj-a/')" "$HOME/work/proj-a"
eq "expand new dir path (~)" "$(ep '~/work/new-dir')" "$HOME/work/new-dir"
eq "expand new dir path (abs)" "$(ep '/tmp/new-dir')" "/tmp/new-dir"
eq "expand new dir path (rel)" "$(ep 'work/sub/new-dir')" "$HOME/work/sub/new-dir"

r() { "$PICK" --resolve "$@"; }
eq "enter = the highlighted folder" "$(r abc "/tmp/x-abc" abc)" "/tmp/x-abc"
eq "enter before the list caught up = first row for what is typed" "$(r abcdef "~/jira/abc" abc)" "~/jira/abcdef"
eq "enter on an empty box = default" "$(r "" "" "")" "~/jira/$("$PICK" --default-name)"
eq "trailing / dropped" "$(r "~/work/" "~/work/" "~/work/")" "~/work"
has "header: worktrees not used outside ~/jira" "$("$PICK" --header '/tmp/x')" "not used outside ~/jira"
has "header: worktrees not used for an existing folder" "$("$PICK" --header '~/jira/PAY-1')" "this folder exists"
lacks "header: worktrees apply to a new ~/jira folder" "$("$PICK" --header '~/jira/PAY-2')" "not used"
printf '[[repos]]\nname = "app"\npath = "~/src/app"\n[[repos]]\nname = "web"\npath = "~/src/web"\n' >"$HOME/external/twigly.toml"
has "header on: ticks the repos" "$(WORKTREE_ON_CREATE=true "$PICK" --header)" "✓ app ✓ web"
has "header off: still names the repos" "$(WORKTREE_ON_CREATE=false "$PICK" --header)" "· app · web"
for i in {1..20}; do printf '[[repos]]\nname = "service-%s"\n' "$i"; done >>"$HOME/external/twigly.toml"
has "header: many repos are cut to one line" "$(WORKTREE_ON_CREATE=true "$PICK" --header)" " more"
for q in "" '~/jira/x' '~/work/new-dir'; do eq "header is 2 lines for [$q]" "$("$PICK" --header "$q" | grep -c '')" 2; done
eq "popup size is COLS ROWS" "$("$PICK" --new-size | grep -cE '^[0-9]+ [0-9]+$')" 1
rm -f "$HOME/external/twigly.toml"

# sync-jira: adds ~/jira/* folders to ~/external/sesh-created.toml + zoxide, idempotently
"$PICK" --sync-jira
created_toml=$(cat "$HOME/external/sesh-created.toml")
has "sync-jira adds PAY-1" "$created_toml" 'name = "PAY-1"'
has "sync-jira adds ~/jira/PAY-1 path" "$created_toml" 'path = "~/jira/PAY-1"'
has "sync-jira adds alpha" "$created_toml" 'name = "alpha"'
before_lines=$(wc -l <"$HOME/external/sesh-created.toml")
"$PICK" --sync-jira
after_lines=$(wc -l <"$HOME/external/sesh-created.toml")
eq "sync-jira is idempotent" "$after_lines" "$before_lines"
command -v zoxide >/dev/null && has "sync-jira adds PAY-1 to zoxide" "$(zoxide query -l)" "$HOME/jira/PAY-1"

# prefix+w rows: field 5 is always the folder; ssh shortcuts and entries in ~ are left out,
# TOML entries come before zoxide, duplicate zoxide paths are dropped, subdirs fold to their root
mkdir -p "$HOME/.config/sesh" "$HOME/jira/PAY-1/subrepo"
command -v zoxide >/dev/null && zoxide add "$HOME/jira/PAY-1/subrepo"
printf 'import = ["~/external/sesh.toml", "~/external/sesh-created.toml"]\n' >"$HOME/.config/sesh/sesh.toml"
printf '[[session]]\nname = "x"\npath = "~/work/proj-b"\nstartup_command = "nvim ."\n[[session]]\nname = "x2"\npath = "~/work/proj-b"\n[[session]]\nname = "box"\npath = "~/work/other"\nstartup_command = "ssh box"\n[[session]]\nname = "nofolder"\n[[session]]\nname = "homey"\npath = "~"\n' >"$HOME/external/sesh.toml"
if command -v sesh >/dev/null; then
    rows_out=$(XDG_CONFIG_HOME="$HOME/.config" "$PICK" --rows)
    pay_row=$(grep -m1 $'^open\tPAY-1\t' <<<"$rows_out" || true)
    eq "prefix+w shows the ~/jira folder" "$(cut -f5 <<<"$pay_row")" "~/jira/PAY-1"
    x_row=$(grep -m1 $'^open\tx\t' <<<"$rows_out" || true)
    eq "prefix+w shows the folder, not the startup command" "$(cut -f5 <<<"$x_row")" "~/work/proj-b"
    has "prefix+w: two saved sessions in one folder both show" "$rows_out" $'open\tx2\t'
    for n in box nofolder homey; do lacks "prefix+w leaves out $n" "$rows_out" $'open\t'"$n"$'\t'; done
    eq "prefix+w TOML comes first" "$(head -1 <<<"$rows_out" | cut -f1)" "open"
    lacks "prefix+w drops zoxide dup of TOML" "$rows_out" $'dir\tPAY-1\t'
    lacks "prefix+w folds ~/jira/PAY-1/subrepo" "$rows_out" $'dir\tsubrepo\t'
    "$PICK" --forget open x "$HOME/work/proj-b" >/dev/null 2>&1
    lacks "prefix+w leaves dismissed rows out" "$(XDG_CONFIG_HOME="$HOME/.config" "$PICK" --rows)" $'open\tx\t'
    rm -f "$HOME/Library/Caches/dotfiles/pick-dismissed.txt"
fi

# prefix+w zoxide folding: ~/.dotfiles, ~/src/<repo>, <jira_base>/<name> fold to their root; only ~/src and <jira_base> folders are listed
if command -v zoxide >/dev/null; then
    d() { "$PICK" --rows | awk -F'\t' '$1 == "dir" { print $3 }'; }
    cnt() { grep -cxF -- "$2" <<<"$1" || true; }
    mkdir -p "$HOME/.dotfiles/rex" "$HOME/src/app/sub/dir" "$HOME/work/proj-a/sub" "$HOME/alt/T-9/repo/x" "$HOME/jira/PAY-1/subrepo" "$HOME/Library/Fonts"
    for z in "$HOME/.dotfiles/rex" "$HOME/src/app/sub/dir" "$HOME/src" "$HOME/work/proj-a/sub" "$HOME/jira/PAY-1/subrepo" "$HOME/alt/T-9/repo/x" "$HOME/Library/Fonts"; do zoxide add "$z"; done
    out=$(d)
    lacks "~/Library never listed" "$out" "$HOME/Library"
    lacks "no ~/.dotfiles/rex" "$out" "$HOME/.dotfiles/rex"
    eq "~/src/app once" "$(cnt "$out" "$HOME/src/app")" 1
    lacks "no ~/src/app/sub" "$out" "$HOME/src/app/sub"
    eq "~/src itself left out" "$(cnt "$out" "$HOME/src")" 0
    lacks "unrelated folder left out" "$out" "$HOME/work/proj-a/sub"
    [[ $(cnt "$out" "$HOME/jira/PAY-1") -le 1 ]] && echo "ok   ~/jira/PAY-1 at most once (sesh row may own it)" || { echo "FAIL ~/jira/PAY-1 listed twice"; fail=1; }
    lacks "other base left out by default" "$out" "$HOME/alt/"
    out=$(NEW_BASE="$HOME/alt" d)
    eq "NEW_BASE folds to alt/T-9" "$(cnt "$out" "$HOME/alt/T-9")" 1
    lacks "NEW_BASE no nested" "$out" "$HOME/alt/T-9/repo"
    # dismiss of a folded root removes the nested zoxide entries too
    "$PICK" --forget dir app "$HOME/src/app" >/dev/null 2>&1
    lacks "dismiss removes nested zoxide" "$(zoxide query -l)" "$HOME/src/app"
    lacks "dismissed dir left out of rows" "$(d)" "$HOME/src/app"
fi
# ---- prefix+w ^d "forget": zoxide + TOML entry gone and staying gone, folder and neighbours untouched
export SESH_TOML="$HOME/dot-sesh.toml"
created="$HOME/external/sesh-created.toml"
mkdir -p "$HOME/src/repo/sub" "$HOME/src/repo2" "$HOME/jira/gone"
printf '[[session]]\nname = "repo"\npath = "~/src/repo"\n# about keep\n[[session]]\nname = "keep"\npath = "~/src/repo2"\n' >"$HOME/real.toml"
ln -sf "$HOME/real.toml" "$HOME/external/sesh.toml"; : >"$SESH_TOML"; : >"$created"
zoxide add "$HOME/src" "$HOME/src/repo" "$HOME/src/repo/sub" "$HOME/src/repo2" "$HOME"
"$PICK" --forget open repo "~/src/repo"
z=$(zoxide query -la)
lacks "forget: repo and subfolders out of zoxide" "$z"$'\n' "/src/repo"$'\n'
lacks "forget: subfolder out of zoxide" "$z" "/src/repo/sub"
has "forget: similar name stays in zoxide" "$z" "/src/repo2"
eq "forget: TOML entry gone, comment + neighbour stay" "$(cat "$HOME/real.toml")" $'# about keep\n[[session]]\nname = "keep"\npath = "~/src/repo2"'
eq "forget: symlinked TOML stays a symlink" "$([ -L "$HOME/external/sesh.toml" ] && echo yes)" yes
eq "forget: folder stays" "$([ -d "$HOME/src/repo/sub" ] && echo yes)" yes
"$PICK" --forget dir src "$HOME/src"
has "forget ~/src: repos under it stay" "$(zoxide query -la)" "/src/repo2"
"$PICK" --forget open homey "~"
has "forget a session in ~: folders under it stay" "$(zoxide query -la)" "/src/repo2"
"$PICK" --sync-jira; has "sync-jira adds gone" "$(cat "$created")" '"gone"'
"$PICK" --forget live gone session:1; "$PICK" --sync-jira
lacks "forgotten jira folder is not synced back (TOML)" "$(cat "$created")" '"gone"'
lacks "forgotten jira folder is not synced back (zoxide)" "$(zoxide query -la)" "/jira/gone"
# ---- prefix+w ^d question: fzf stub answers $ANSWER and saves the choices, rex stub logs
mkdir -p "$HOME/.local/bin" "$HOME/src/qq"
printf '#!/bin/sh\ncat >"$HOME/choices"; [ -n "$ANSWER" ] || exit 130; grep "^$ANSWER" "$HOME/choices"\n' >"$HOME/.local/bin/fzf"
printf '#!/bin/sh\necho "$*" >>"$HOME/rexlog"\n' >"$HOME/.local/bin/rex"; chmod +x "$HOME/.local/bin/"{fzf,rex}
entry=$'[[session]]\nname = "qq"\npath = "~/src/qq"'; dis="$HOME/Library/Caches/dotfiles/pick-dismissed.txt"
q() { printf '%s\n' "$entry" >"$created"; : >"$HOME/rexlog"; rm -f "$dis"; ANSWER=$1 "$PICK" --dismiss "$2" qq "$3"; }
q "" live session:9; eq "^d esc: session stays" "$(cat "$HOME/rexlog")" ""; eq "^d esc: entry stays" "$(cat "$created")" "$entry"
has "^d names the file it would remove from" "$(cat "$HOME/choices")" "external/sesh-created.toml"
q close live session:9; eq "^d close: session closed" "$(cat "$HOME/rexlog")" "session kill session:9"; eq "^d close: entry stays" "$(cat "$created")" "$entry"
q remove live session:9; eq "^d remove: session closed" "$(cat "$HOME/rexlog")" "session kill session:9"; lacks "^d remove: entry gone" "$(cat "$created")" qq
q dismiss open "~/src/qq"; has "^d dismiss: hidden" "$(cat "$dis")" $'open\tqq'; eq "^d dismiss: entry stays" "$(cat "$created")" "$entry"
q remove open "~/src/qq"; lacks "^d remove, not open: entry gone" "$(cat "$created")" qq; eq "^d remove: folder stays" "$([ -d "$HOME/src/qq" ] && echo yes)" yes
printf '' >"$created"; ANSWER="" "$PICK" --dismiss live nowhere session:8; lacks "^d unsaved session: nothing to remove" "$(cat "$HOME/choices")" remove
# ---- creating: /tmp sessions are not saved, ~/jira ones are (rex is the stub above, so no session opens)
x="/tmp/newsession-test-$$"; : >"$created"
"$PICK" --new c "$x" >/dev/null 2>&1; eq "/tmp folder made" "$([ -d "$x" ] && echo yes)" yes; eq "/tmp session not saved" "$(cat "$created")" ""; rmdir "$x"
"$PICK" --new c "~/tmp/x" >/dev/null 2>&1; eq "~/tmp folder made" "$([ -d "$HOME/tmp/x" ] && echo yes)" yes; eq "~/tmp session not saved" "$(cat "$created")" ""
"$PICK" --new c "~/jira/APPLE-1-x" >/dev/null 2>&1; has "~/jira session saved" "$(cat "$created")" "~/jira/APPLE-1-x"
exit $fail
