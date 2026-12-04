#!/usr/bin/env bash
# worktree.sh: Twigly worktrees in $WORKTREE_BASE/NAME/<repo> (default ~/jira); prints the folder.
#   worktree.sh                                  (asks name, pick repos with fzf: space/tab select several)
#   worktree.sh PAY-1234 ~/src/twigly ~/src/bansho
#   worktree.sh --hook PAY-1234                  (herdr prefix+n new space; exit 3 = WORKTREE_ON_CREATE off)
#   worktree.sh --settings                       (prints WORKTREE_ON_CREATE, base, Twigly script; for setup.sh check)
# Settings: `[export] NAME=value` lines in ~/external/.bash_profile or .bashrc (read, not run), env wins:
#   WORKTREE_ON_CREATE=true, WORKTREE_BASE, TWIGLY_SCRIPT
# Log of every run: ~/.cache/herdr-pick/worktree.log   Check: ~/.dotfiles/setup.sh check
set -euo pipefail
log="$HOME/.cache/herdr-pick/worktree.log"
mkdir -p "${log%/*}"
say() { printf '%s %s\n' "$(date '+%F %T')" "$*" >>"$log"; }
# setting NAME: env, else the last NAME= line in ~/external (quotes stripped, ~ expanded)
setting() {
    local v="${!1:-}"
    [[ -n $v ]] || v=$(cat "$HOME/external/.bash_profile" "$HOME/external/.bashrc" 2>/dev/null |
        sed -nE "s/^[[:space:]]*(export[[:space:]]+)?$1=//p" | tail -1 | tr -d "\"'")
    printf '%s' "${v/#\~/$HOME}"
}
base=$(setting WORKTREE_BASE); base=${base:-$HOME/jira}
twigly=$(setting TWIGLY_SCRIPT); twigly=${twigly:-/Applications/Twigly.app/Contents/Resources/twigly-wt.sh}
[[ ${1:-} == --settings ]] && { printf '%s\n' "$(setting WORKTREE_ON_CREATE)" "$base" "$twigly"; exit; }
trap 'say "exit $?"' EXIT
say "---- worktree.sh $* (base=$base twigly=$twigly)"
hook=0
if [[ ${1:-} == --hook ]]; then
    hook=1
    shift
    on=$(setting WORKTREE_ON_CREATE)
    say "WORKTREE_ON_CREATE=${on:-<not set>}"
    [[ $on == true ]] || exit 3
fi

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
((${#repos[@]})) || { ((hook)) && exit 3; exit 1; }  # esc in prefix+n = plain folder
[[ -x $twigly ]] || { say "no Twigly script at $twigly"; echo "worktree: no Twigly script at $twigly" >&2; exit 1; }

args=()
for r in "${repos[@]}"; do args+=(--root="${r/#\~/$HOME}"); done
"$twigly" create --name="$name" --dest="$base/$name" "${args[@]}" 2>&1 | tee -a "$log" >&2
echo "$base/$name"
