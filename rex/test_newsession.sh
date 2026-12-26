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

out=$(s ""); first=$(head -1 <<<"$out" | cut -f1,2)
eq "empty query: default row first" "$first" "$(printf 'default\t%s' "$("$PICK" --default-name)")"
lacks "empty query: no existing folders" "$out" $'jira\t'
has "typing finds an existing folder" "$(s "PAY-1")" "exists"
mkdir -p "$HOME/Library/Caches/dotfiles"; printf 'open\tPAY-1\n' >"$HOME/Library/Caches/dotfiles/pick-dismissed.txt"
has "typing says when it is hidden in prefix+w" "$(s "PAY-1")" "hidden in prefix+w"; rm "$HOME/Library/Caches/dotfiles/pick-dismissed.txt"
mkdir "$HOME/jira/APP-77"; lacks "a ticket with a folder is not offered as new" "$(s "")" $'ticket\tAPP-77\t'; rmdir "$HOME/jira/APP-77"
has "empty query lists open tickets" "$out" $'ticket\tAPP-77\t'
lacks "done tickets are skipped" "$out" "OPS-9"
out=$(s "pay"); has "ticket by key prefix, case-insens" "$out" $'ticket\tPAY-1234\t'
eq "jira folder before ticket" "$(head -1 <<<"$out" | cut -f1)" jira
has "ticket by title" "$(s "dark")" $'ticket\tAPP-77\t'
lacks "no default row while typing" "$(s "dark")" $'default\t'
eq "nothing matches" "$(s "zzzz")" ""
out=$(s "~/work/pro"); has "path completion" "$out" $'dir\t~/work/proj-a/\t'; lacks "path completion filters" "$out" "other"
has "path completion (second)" "$out" $'dir\t~/work/proj-b/\t'
has "path substring completion" "$(s "~/work/oj-a")" $'dir\t~/work/proj-a/\t'
has "path symlink completion" "$(s "~/work/link")" $'dir\t~/work/link-dir/\t'
has "relative path completion" "$(s "work/pro")" $'dir\t~/work/proj-a/\t'
has "new dir hint for non-existent path" "$(s "~/work/brand-new")" $'newdir\t~/work/brand-new\t'
out=$(s "$HOME/work/"); has "absolute path completion" "$out" $'dir\t'"$HOME/work/other/"
has "sesh folders" "$(s "~/work/proj-b")" $'sesh\t~/work/proj-b/'
command -v zoxide >/dev/null && has "zoxide folders" "$(s "~/work/proj-a")" $'zoxide\t~/work/proj-a/'
command -v zoxide >/dev/null && has "zoxide on bare name" "$(s "proj-a")" $'zoxide\t~/work/proj-a/'
has "~ alone" "$(s "~")" $'dir\t~/\t'
eq "no tickets dir -> no error" "$(BANSHO_DIR=$T/none s "pay" | cut -f1)" "jira"

ep() { "$PICK" --expand-path "$1"; }
eq "expand plain name -> ~/jira" "$(ep 'my-task')" "$HOME/jira/my-task"
eq "expand existing path" "$(ep '~/work/proj-a/')" "$HOME/work/proj-a"
eq "expand new dir path (~)" "$(ep '~/work/new-dir')" "$HOME/work/new-dir"
eq "expand new dir path (abs)" "$(ep '/tmp/new-dir')" "/tmp/new-dir"
eq "expand new dir path (rel)" "$(ep 'work/sub/new-dir')" "$HOME/work/sub/new-dir"

r() { "$PICK" --resolve "$@"; }
eq "empty enter = highlighted default" "$(r '' '' default 2030-01-01 x)" 2030-01-01
eq "enter on prefix match uses suggestion" "$(r '' 'pa' ticket PAY-1234 'PAY-1234 Refund')" PAY-1234
eq "enter, ticket matched by title" "$(r '' 'refund' ticket PAY-1234 '  PAY-1234  Refund flow')" PAY-1234
eq "enter, no match = typed verbatim" "$(r '' 'brand-new' jira alpha alpha)" brand-new
eq "alt-enter = typed" "$(r alt-enter 'pa' ticket PAY-1234 x)" pa
eq "alt-enter, empty = default name" "$(r alt-enter '' default "${today}_c" x)" "$("$PICK" --default-name)"
eq "enter, nothing highlighted = typed" "$(r '' 'foo' '' '' '')" foo
eq "enter, relative path matches ~/ dir" "$(r '' 'work/pro' dir '~/work/proj-a/' x)" "~/work/proj-a"
eq "enter, bare name with zoxide row = typed" "$(r '' 'proj-a' zoxide '~/work/proj-a/' x)" proj-a
eq "typed text is trimmed" "$(r alt-enter '  foo  ' '' '' '')" foo
eq "trailing / dropped" "$(r '' '~/work/pro' dir '~/work/proj-a/' x)" "~/work/proj-a"
eq "nothing at all = default name" "$(r '' '' '' '' '')" "$("$PICK" --default-name)"
has "header names the default" "$("$PICK" --header)" "empty = ~/jira/"
has "header warns worktrees outside ~/jira" "$("$PICK" --header '~/work/new-dir')" "worktrees not configured outside ~/jira"
lacks "header no warn for ~/jira path" "$("$PICK" --header '~/jira/PAY-2')" "not configured"
lacks "header no warn for plain name" "$("$PICK" --header 'PAY-2')" "not configured"
printf '[[repos]]\nname = "app"\npath = "~/src/app"\n[[repos]]\nname = "web"\npath = "~/src/web"\n' >"$HOME/external/twigly.toml"
has "header on: ticks the repos" "$(WORKTREE_ON_CREATE=true "$PICK" --header)" "✓ app ✓ web"
has "header off: still names the repos" "$(WORKTREE_ON_CREATE=false "$PICK" --header)" "· app · web"
for i in {1..20}; do printf '[[repos]]\nname = "service-%s"\n' "$i"; done >>"$HOME/external/twigly.toml"
has "header: many repos are cut to one line" "$(WORKTREE_ON_CREATE=true "$PICK" --header)" " more"
for q in "" x '~/work/new-dir'; do eq "header is 3 lines for [$q]" "$("$PICK" --header "$q" | grep -c '')" 3; done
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
exit $fail
