#!/usr/bin/env bash
# worktree.sh: Twigly worktrees in $WORKTREE_BASE/NAME/<repo> (default ~/jira); prints the folder.
#   worktree.sh                                  (asks name, pick repos with fzf: space/tab select several)
#   worktree.sh PAY-1234 ~/src/twigly ~/src/bansho
#   WORKTREE_BRANCH=fix/login worktree.sh PAY-1234 …   (branch name; default = the folder name)
#   worktree.sh --settings                       (prints worktree_on_create, base, Twigly script; for setup.sh check)
#   worktree.sh --envrc DIR                      (write DIR/.envrc for direnv: $TICKET, $JIRA_TICKET_URL, .env.local; then `direnv allow`)
#   worktree.sh --state | --set true|false       (Rex prefix+n title: "on|off env|file" or "ask"; its y/n saves it)
# Settings (env wins): worktree_on_create in ~/external/dotfiles.toml (WORKTREE_ON_CREATE; unset = prefix+n
#   asks y/n once and saves it), base = Twigly's worktree_base in ~/external/twigly.toml (WORKTREE_BASE),
#   TWIGLY_SCRIPT. An old `export WORKTREE_ON_CREATE=` line in ~/external/.bashrc counts until ./setup.sh fix.
# Log of every run: ~/Library/Logs/dotfiles/worktree.log   Check: ~/.dotfiles/setup.sh check
set -euo pipefail
log="$HOME/Library/Logs/dotfiles/worktree.log"
mkdir -p "${log%/*}"
say() { printf '%s %s\n' "$(date '+%F %T')" "$*" >>"$log"; }
# toml FILE KEY: KEY's value (quotes + trailing comment stripped)
toml() { { sed -nE "s/^[[:space:]]*$2[[:space:]]*=[[:space:]]*//p" "$1" 2>/dev/null || true; } | tail -1 | sed -E 's/[[:space:]]*#.*$//; s/^"(.*)"$/\1/'; }
settings="$HOME/external/dotfiles.toml"
if [[ ${1:-} == --set ]]; then
    [[ ${2:-} == true || ${2:-} == false ]] || { echo "usage: worktree.sh --set true|false" >&2; exit 2; }
    mkdir -p "${settings%/*}"
    if grep -qsE '^[[:space:]]*worktree_on_create[[:space:]]*=' "$settings"; then
        sed -i '' -E "s/^[[:space:]]*worktree_on_create[[:space:]]*=.*/worktree_on_create = $2/" "$settings"
    else
        printf '\n# prefix+n: make Twigly worktrees for a new space (^t in prefix+n flips it)\nworktree_on_create = %s\n' "$2" >>"$settings"
    fi
    say "worktree_on_create = $2 (saved by prefix+n)"
    exit
fi
# envrc DIR: ticket-level .envrc (once; never overwrites) so every repo under DIR sees $TICKET. Extra secrets/vars go in DIR/.env.local
envrc() {
    local d=${1%/} t; t=$(basename "$d")
    [[ -d $d ]] || { echo "worktree: no folder $d" >&2; return 1; }
    command -v direnv >/dev/null || return 0
    if [[ ! -e $d/.envrc ]]; then
        printf '# ticket env (worktree.sh --envrc). Extra vars: %s/.env.local (KEY=VALUE, no `direnv allow` needed)\nexport TICKET=%q\nexport JIRA_TICKET_URL="${JIRA_URL:-}/browse/%s"\ndotenv_if_exists .env.local\n' "$d" "$t" "$t" >"$d/.envrc"
        say "wrote $d/.envrc"
    fi
    direnv allow "$d/.envrc" 2>>"$log" || true
}
if [[ ${1:-} == --envrc ]]; then envrc "${2:?usage: worktree.sh --envrc DIR}"; exit; fi
src=env
on=${WORKTREE_ON_CREATE:-}
[[ -n $on ]] || { src=file; on=$(toml "$settings" worktree_on_create); }
[[ -n $on ]] || on=$({ cat "$HOME/external/.bash_profile" "$HOME/external/.bashrc" 2>/dev/null || true; } |
    sed -nE 's/^[[:space:]]*(export[[:space:]]+)?WORKTREE_ON_CREATE=//p' | tail -1 | tr -d "\"'")
base=${WORKTREE_BASE:-$(toml "$HOME/external/twigly.toml" worktree_base)}; base=${base:-~/jira}; base=${base/#\~/$HOME}
twigly=${TWIGLY_SCRIPT:-/Applications/Twigly.app/Contents/Resources/twigly-wt.sh}
[[ ${1:-} == --settings ]] && { printf '%s\n' "$on" "$base" "$twigly"; exit; }
if [[ ${1:-} == --state ]]; then
    case $on in true) echo "on $src" ;; "") echo ask ;; *) echo "off $src" ;; esac
    exit
fi
trap 'say "exit $?"' EXIT
say "---- worktree.sh $* (base=$base twigly=$twigly)"
name=${1:-}
repos=("${@:2}")
[[ -n $name ]] || read -rp "ticket name: " name
[[ -n $name ]] || exit 1
if ((${#repos[@]} == 0)); then
    mapfile -t repos < <(sed -n 's/^path = "\(.*\)"/\1/p' ~/external/twigly.toml |
        fzf --multi --no-height --marker='✓ ' --bind 'load:select-all,space:toggle+down,tab:toggle+down,ctrl-a:toggle-all' \
            --prompt="repos for $name > " --header='all selected   space/tab: untick   ctrl-a: none/all   enter: create')
fi
say "repos: ${repos[*]:-<none picked>}"
((${#repos[@]})) || exit 1
[[ -x $twigly ]] || { say "no Twigly script at $twigly"; echo "worktree: no Twigly script at $twigly" >&2; exit 1; }

args=()
for r in "${repos[@]}"; do args+=(--root="${r/#\~/$HOME}"); done
"$twigly" create --name="${WORKTREE_BRANCH:-$name}" --dest="$base/$name" "${args[@]}" 2>&1 | tee -a "$log" >&2
envrc "$base/$name" || true
echo "$base/$name"
