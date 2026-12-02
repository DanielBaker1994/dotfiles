#!/usr/bin/env bash
# doctor.sh: checks what this machine needs (tools, build, symlinks, toml files, worktree setting)
# and shows how herdr prefix+n turns a new space into worktrees. Read-only; prints the fix for each ✘.
#   ~/.dotfiles/doctor.sh
D="$HOME/.dotfiles"
ok() { printf '  \033[32m✔\033[0m %s\n' "$1"; }
bad() { printf '  \033[31m✘\033[0m %s  \033[2m→ %s\033[0m\n' "$1" "$2"; }
head() { printf '\n\033[1m%s\033[0m\n' "$1"; }

head "Tools"
for t in herdr sesh zoxide fzf jq git cargo; do
    command -v "$t" >/dev/null && ok "$t" || bad "$t missing" "brew install $t"
done
[ -f "$HOME/external/.bashrc" ] && source "$HOME/external/.bashrc" >/dev/null 2>&1
twigly="${TWIGLY_SCRIPT:-/Applications/Twigly.app/Contents/Resources/twigly-wt.sh}"
[ -x "$twigly" ] && ok "Twigly script  ${twigly/#$HOME/\~}" || bad "Twigly script missing: $twigly" "install Twigly.app or set TWIGLY_SCRIPT in ~/external/.bashrc"

head "Build"
bin="$D/sesh/bin/herdr-pick"
if [ ! -x "$bin" ]; then
    bad "herdr-pick not built" "$D/sesh/build-herdr-pick.sh"
elif [ -n "$(find "$D/sesh/herdr-pick/src" "$D/sesh/herdr-pick/Cargo.toml" -newer "$bin" -print -quit)" ]; then
    bad "herdr-pick older than its source" "$D/sesh/build-herdr-pick.sh  (prefix+w also rebuilds it)"
else
    ok "herdr-pick built  ~/.dotfiles/sesh/bin/herdr-pick"
fi

head "Symlinks"
if out=$(bash "$D/symlinks.sh" --check 2>&1); then
    ok "all symlinks OK"
else
    grep -E '✘|·|⚠' <<<"$out" | sed 's/^/  /'
    bad "symlinks need fixing" "$D/symlinks.sh --fix"
fi

head "TOML files (~/external, machine-local)"
for f in sesh.toml sesh-created.toml; do
    [ -e "$HOME/external/$f" ] && ok "~/external/$f" || bad "~/external/$f missing (sesh crashes)" "$D/symlinks.sh --fix"
done
tt="$HOME/external/twigly.toml"
if [ -f "$tt" ]; then
    n=$(grep -c '^\[\[repos\]\]' "$tt")
    ((n > 0)) && ok "~/external/twigly.toml  $n repos: $(sed -n 's/^name = "\(.*\)"/\1/p' "$tt" | paste -sd' ' -)" ||
        bad "~/external/twigly.toml has no [[repos]]" "add repos in the Twigly app"
else
    bad "~/external/twigly.toml missing (worktree repo list)" "open Twigly.app once, add repos"
fi

head "Worktree on new space"
base="${WORKTREE_BASE:-$HOME/jira}"
if [[ ${WORKTREE_ON_CREATE:-false} == true ]]; then
    ok "WORKTREE_ON_CREATE=true  (prefix+n makes worktrees in ${base/#$HOME/\~})"
else
    bad "WORKTREE_ON_CREATE is off (prefix+n makes a plain folder)" "echo 'export WORKTREE_ON_CREATE=true' >> ~/external/.bashrc"
fi
grep -q 'connect-herdr.sh new' "$D/herdr/config.toml" && ok "prefix+n bound in herdr/config.toml" || bad "prefix+n not bound" "check herdr/config.toml"

head "How prefix+n makes worktrees"
cat <<EOF
  prefix+n                        herdr/config.toml  -> sesh/connect-herdr.sh new
  type a new name, enter          sesh/bin/herdr-pick new (newspace.rs)
  bash/worktree.sh --hook NAME    exits 3 if WORKTREE_ON_CREATE != true -> plain folder
  pick repos (fzf)                list from ~/external/twigly.toml
  Twigly twigly-wt.sh create      -> ${base/#$HOME/\~}/NAME/<repo>, branch NAME
  space opens there               saved to ~/external/sesh-created.toml
EOF
