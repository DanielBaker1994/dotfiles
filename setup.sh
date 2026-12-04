#!/usr/bin/env bash
# setup.sh: the ONLY setup/install/check script for this repo. Never add another; add a subcommand here.
#   ./setup.sh               interactive: checks everything, asks before each fix (answer a = yes to all)
#   ./setup.sh -y [CMD]      same, every question answered yes
#   ./setup.sh check         read-only: dependencies first, then build, symlinks, ~/external, worktrees
#   ./setup.sh install       everything, no questions: dependencies, symlinks, herdr plugins, build, apps, macOS tweaks
#   ./setup.sh plan          print every command `install` would run, change nothing (also: ./setup.sh plan apps)
#   ./setup.sh deps          brew install every missing dependency (the DEPS table below)
#   ./setup.sh fix           repair symlinks and create missing ~/external toml placeholders
#   ./setup.sh build         build herdr-pick (sesh/bin/herdr-pick; prefix+w also rebuilds it when stale)
#   ./setup.sh node          npm install the markdown node helpers (log: ~/.local/share/markdown_generator/npm-install.log)
#   ./setup.sh apps [NAME|ZIP]  install/update bansho, twigly, murmur from their GitHub release (or a downloaded zip)
#   ./setup.sh remote HOST   OSC 52 clipboard for vim on a remote box (yanks land in the Mac clipboard)
#   ./setup.sh sudo-cache    one sudo password lasts 60 min in every terminal (off: sudo rm /etc/sudoers.d/dotfiles)
#   ./setup.sh test          markdown regression check: mdgen.py test (--update records a new baseline)
set -uo pipefail
DOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BACKUP_PREFIX="${BACKUP_PREFIX:-/tmp/backup_configs}"
BIN="$DOT/sesh/bin/herdr-pick"
# Every dependency, in one place. A new tool a config/script needs = one line here; nothing else.
#   WHAT (command, or a path for apps/fonts) | brew formula, "cask:NAME", or "-" (manual) | what needs it
DEPS=(
    "git|git|everything"
    "herdr|-|terminal multiplexer, prefix keys + plugins (https://herdr.dev)"
    "/Applications/Herdr.app|cask:herdr-app|herdr desktop app"
    "/Applications/Ghostty.app|cask:ghostty|terminal"
    "/Applications/AeroSpace.app|cask:nikitabobko/tap/aerospace|window tiling"
    "borders|felixkratz/formulae/borders|window borders (aerospace)"
    "$HOME/Library/Fonts/HackNerdFont-Regular.ttf|cask:font-hack-nerd-font|terminal + markdown font"
    "sesh|sesh|prefix+w session list"
    "zoxide|zoxide|cd, prefix+w folders"
    "fzf|fzf|worktree, ff, pickers"
    "fd|fd|prefix+w folders"
    "jq|jq|herdr plugins"
    "bat|bat|ff preview"
    "rg|ripgrep|nvim search"
    "nvim|neovim|editor"
    "lazygit|lazygit|git UI"
    "starship|starship|prompt"
    "tmux|tmux|~/.tmux.conf"
    "cargo|rust|builds herdr-pick"
    "python3|python|mdgen (markdown)"
    "pandoc|pandoc|mdgen"
    "weasyprint|weasyprint|mdgen PDF"
    "pdftoppm|poppler|mdgen PNG preview"
    "magick|imagemagick|mdgen PNG preview"
    "node|node|mdgen mermaid, math, email"
    "/Applications/Google Chrome.app|cask:google-chrome|mdgen mermaid, email"
)
MDGEN="$DOT/markdown_generator/mdgen.py"
# ~/TARGET|REPO_SOURCE
LINKS=(
    ".bash_profile|bash/.bash_profile"
    ".bashrc|bash/.bashrc"
    ".inputrc|bash/.inputrc"
    ".tmux.conf|tmux/.tmux.conf"
    ".config/nvim|nvim"
    ".config/sesh|sesh"
    ".config/starship.toml|starship/starship.toml"
    ".config/herdr/config.toml|herdr/config.toml"
    ".config/lazygit/config.yml|lazygit/config.yml"
    ".config/ghostty|ghostty"
    ".config/git/config|git/config"
    ".config/aerospace/aerospace.toml|aerospace/aerospace.toml"
    ".config/borders/bordersrc|borders/bordersrc"
    "Library/Application Support/com.mitchellh.ghostty/config.ghostty|ghostty/config.ghostty"
)
STALE_LINKS=(.kitty .config/kitty tmux_connect.sh .local/bin/apps-update)
# sesh/sesh.toml imports these; sesh panics (breaking prefix+w) when one is missing
SESH_TOMLS=("$HOME/external/sesh.toml" "$HOME/external/sesh-created.toml")

ok() { printf '\033[32m  ✔ %s\033[0m\n' "$1"; }
bad() { printf '  \033[31m✘\033[0m %s%s\n' "$1" "${2:+$(printf '  \033[2m→ %s\033[0m' "$2")}"; }
warn() { printf '\033[33m  ! %s\033[0m\n' "$1"; }
hd() { printf '\n\033[1m%s\033[0m\n' "$1"; }
# y/N question; "a" = yes to this and every later one (YES_ALL, also ./setup.sh -y)
ask() {
    local a
    if dry; then printf '%s [plan: yes]\n' "$1"; return 0; fi
    if [ "${YES_ALL:-0}" = 1 ]; then printf '%s [y/N/a] a\n' "$1"; return 0; fi
    read -rp "$1 [y/N/a] " a
    [[ $a == [aA]* ]] && export YES_ALL=1
    [[ $a == [yYaA]* ]]
}
tl() { printf '%s' "${1/#"$HOME"/\~}"; }
# run CMD...: print the exact command, run it (DRY=1, i.e. ./setup.sh plan: print only); on failure print it to retry by hand
run() {
    local e
    show "$@"
    dry && return 0
    "$@" && return 0
    e=$?
    printf '\033[31m  ✘ exit %s. Retry by hand:\n    %s\033[0m\n' "$e" "$(quote "$@")" >&2
    return "$e"
}
# try CMD...: like run, but failing is fine (pkill with nothing running, unloading something not loaded)
try() { show "$@"; dry || "$@" >/dev/null 2>&1 || true; }
show() { local c; c="$(quote "$@")"; printf '\033[2m  $ %s\033[0m\n' "${c//"$HOME"/\~}" >&2; }
quote() { local c; c="$(printf '%q ' "$@")"; printf '%s' "${c% }"; }
dry() { [ "${DRY:-0}" = 1 ]; }

# ---- dependencies (DEPS) ----

have() { case $1 in /*) [ -e "$1" ] ;; *) command -v "$1" >/dev/null ;; esac; }
how() { case $1 in -) echo "install by hand" ;; cask:*) echo "brew install --cask ${1#cask:}" ;; *) echo "brew install $1" ;; esac; }

# prints a line per dependency; fails if any is missing
deps_check() {
    local d w i n=0
    command -v brew >/dev/null || { bad "Homebrew missing" "https://brew.sh"; n=1; }
    for d in "${DEPS[@]}"; do
        IFS='|' read -r w i _ <<<"$d"
        have "$w" && ok "$(tl "$w")" || { bad "$(tl "$w") missing (${d##*|})" "$(how "$i")"; n=$((n + 1)); }
    done
    ((n == 0))
}

# brew-installs every missing dependency (asks first when ASK=1)
deps_fix() {
    local d w i fs=() cs=() ms=()
    for d in "${DEPS[@]}"; do
        IFS='|' read -r w i _ <<<"$d"
        have "$w" && continue
        case $i in -) ms+=("$(tl "$w"): ${d##*|}") ;; cask:*) cs+=("${i#cask:}") ;; *) fs+=("$i") ;; esac
    done
    if ((${#fs[@]} + ${#cs[@]})); then
        if [ "${ASK:-0}" = 1 ] && ! ask "brew install ${fs[*]} ${cs[*]/#/--cask }?"; then return 0; fi
        ((${#fs[@]})) && run brew install "${fs[@]}"
        ((${#cs[@]})) && run brew install --cask "${cs[@]}"
    fi
    ((${#ms[@]})) && printf '  \033[33m! install by hand: %s\033[0m\n' "${ms[@]}"
    return 0
}

# ---- rule: setup.sh is the only setup script ----

# any other tracked setup/install/update/bootstrap script, Makefile or brew list breaks the rule
rogue_scripts() {
    git -C "$DOT" ls-files | grep -i -E '(^|/)([^/]*(setup|install|update|bootstrap|deps)[^/]*\.(sh|bash|py|txt)|Makefile|Brewfile)$' |
        grep -v -x -E 'setup\.sh|herdr/plugins/.*'
}

# sudo cache: one password, valid 60 min in every terminal (sudo's default: 5 min, this tab only)
SUDO_CACHE=/etc/sudoers.d/dotfiles
sudo_cache_line() { printf 'Defaults:%s timestamp_timeout=60, timestamp_type=global\n' "$(id -un)"; }
sudo_cache_ok() { [ -e "$SUDO_CACHE" ]; }   # 0440 root: only its existence is visible without sudo
sudo_cache_fix() {
    local t; t="$(mktemp)"
    sudo_cache_line >"$t"
    run /usr/sbin/visudo -cqf "$t" && run sudo /usr/bin/install -m 0440 -o root -g wheel "$t" "$SUDO_CACHE"
    rm -f "$t"
}

# sudo once per run; a background loop keeps the timestamp fresh (no password stored)
sudo_keepalive() {
    sudo -v || return 1
    [ -n "${SUDO_KEEPALIVE_PID:-}" ] && return 0
    local owner=$$
    ( while kill -0 "$owner" 2>/dev/null; do sudo -n -v 2>/dev/null || exit; sleep 30; done ) &
    SUDO_KEEPALIVE_PID=$!
    export SUDO_KEEPALIVE_PID
    trap 'kill "$SUDO_KEEPALIVE_PID" 2>/dev/null' EXIT
}

# ---- symlinks + ~/external placeholders ----

# link_state TARGET SOURCE: OK | MISSING | WRONG | CONFLICT | BROKEN
link_state() {
    local t=$1 s=$2 rt
    [ -e "$s" ] || { echo BROKEN; return; }
    rt=$(cd "$t" 2>/dev/null && pwd -P)
    if [ -n "$rt" ] && [ "$rt" = "$(cd "$s" 2>/dev/null && pwd -P)" ]; then echo OK
    elif [ -L "$t" ]; then [ "$(readlink "$t")" = "$s" ] && echo OK || echo WRONG
    elif [ -e "$t" ]; then echo CONFLICT
    else echo MISSING; fi
}

# AeroSpace reads ~/.aerospace.toml before ~/.config/aerospace/aerospace.toml, so a stray one wins
shadowed() {
    local f="$HOME/.aerospace.toml"
    { [ -e "$f" ] || [ -L "$f" ]; } && [ "$(readlink "$f" 2>/dev/null)" != "$DOT/aerospace/aerospace.toml" ]
}

# old links into this repo whose source is gone
stale_links() {
    local l
    for l in "${STALE_LINKS[@]}"; do
        l="$HOME/$l"
        [ -L "$l" ] && [ ! -e "$l" ] && [[ $(readlink "$l") == "$DOT"/* ]] && echo "$l"
    done
}

# prints each problem `fix` repairs; fails if there is any
links_check() {
    local l t s n=0
    for l in "${LINKS[@]}"; do
        t="$HOME/${l%%|*}" s="$DOT/${l#*|}"
        case $(link_state "$t" "$s") in
            OK) continue ;;
            MISSING) bad "$(tl "$t") missing (-> $(tl "$s"))" ;;
            WRONG) bad "$(tl "$t") points to $(readlink "$t"), expected $(tl "$s")" ;;
            CONFLICT) bad "$(tl "$t") is a real file/dir in the way" ;;
            BROKEN) bad "$(tl "$t"): source missing $(tl "$s")" ;;
        esac
        n=$((n + 1))
    done
    while IFS= read -r t; do bad "$(tl "$t") stale link -> $(readlink "$t")"; n=$((n + 1)); done < <(stale_links)
    for t in "${SESH_TOMLS[@]}"; do
        [ -e "$t" ] || { bad "$(tl "$t") missing (sesh crashes)"; n=$((n + 1)); }
    done
    shadowed && { bad "~/.aerospace.toml shadows our aerospace config"; n=$((n + 1)); }
    ((n == 0))
}

# ~/.gitconfig used to link into this repo; make it a machine-local file with the same identity, minus aliases
gitconfig_migrate() {
    local f="$HOME/.gitconfig" tmp
    [ -L "$f" ] && [[ $(readlink "$f") == "$DOT"/* ]] || return 0
    tmp="$(mktemp)"
    if ! cp -L "$f" "$tmp" 2>/dev/null; then
        rm -f "$tmp"
        warn "~/.gitconfig links to a missing file; leaving it (set identity: git config --global user.name/email)"
        return 0
    fi
    run rm "$f" && run mv "$tmp" "$f"
    try git config -f "$f" --remove-section alias
    try git config -f "$f" --remove-section filter.lfs
    warn "~/.gitconfig is now a machine-local file (was a link into the repo); check user.name/email"
}

# repairs everything links_check reports; anything in the way is moved to $BACKUP_PREFIX-<time>
links_fix() {
    local l t s rel backup
    backup="$BACKUP_PREFIX-$(date +%s)"
    for l in "${LINKS[@]}"; do
        t="$HOME/${l%%|*}" s="$DOT/${l#*|}"
        case $(link_state "$t" "$s") in
            OK) continue ;;
            BROKEN) warn "skip (source missing): $(tl "$s")"; continue ;;
        esac
        [ -L "$t" ] && run rm "$t"
        if [ -e "$t" ]; then   # something real in the way: keep it under $backup
            rel="${t#"$HOME"/}"
            run mkdir -p "$backup/$(dirname "$rel")"
            run mv "$t" "$backup/$rel"
        fi
        run mkdir -p "$(dirname "$t")"
        run ln -s "$s" "$t"
    done
    while IFS= read -r t; do run rm "$t"; done < <(stale_links)
    # empty sesh import targets; never touch an existing file or link (~/src/home_server links its own sessions here)
    for t in "${SESH_TOMLS[@]}"; do
        [ -e "$t" ] || [ -L "$t" ] && continue
        run mkdir -p "${t%/*}"
        run touch "$t"
    done
    if shadowed; then
        run mkdir -p "$backup" && run mv "$HOME/.aerospace.toml" "$backup/"
    fi
    gitconfig_migrate
    dry || { links_check >/dev/null && ok "all ${#LINKS[@]} symlinks OK"; }
}

# ---- build: herdr-pick (offline first, network fallback) ----

stale() {
    [ -n "$(find "$DOT/sesh/herdr-pick/src" "$DOT/sesh/herdr-pick/Cargo.toml" "$DOT/sesh/herdr-pick/Cargo.lock" \
        -newer "$BIN" -print -quit 2>/dev/null)" ]
}

build() {
    local m="$DOT/sesh/herdr-pick/Cargo.toml"
    run cargo build --release --offline --manifest-path "$m" ||
        { warn "offline build failed, retrying online"; run cargo build --release --manifest-path "$m"; } || return 1
    run mkdir -p "${BIN%/*}"
    # copy then rename: overwriting in place keeps the inode and macOS kills the new build (signature cache)
    run cp "$DOT/sesh/herdr-pick/target/release/herdr-pick" "$BIN.new" && run mv -f "$BIN.new" "$BIN"
}

# ---- repos: every clone at ~/src/<repo> ----

# ✘ for a git repo in ~ or ~/.config (old homes) and for a ~/external/twigly.toml path that is gone
repos_check() {
    local d p n=0
    for d in "$HOME"/* "$HOME"/.config/*; do
        [ -e "$d/.git" ] || continue
        bad "repo outside ~/src: $(tl "$d")" "mv $(tl "$d") ~/src/$(basename "$d")  (then fix paths: rg $(tl "$d"))"
        n=$((n + 1))
    done
    while IFS= read -r p; do
        [ -d "${p/#\~/$HOME}" ] || { bad "~/external/twigly.toml: $p does not exist" "fix the path in Twigly.app"; n=$((n + 1)); }
    done < <(sed -n 's/^path = "\(.*\)"/\1/p' "$HOME/external/twigly.toml" 2>/dev/null)
    ((n)) || ok "$(find "$HOME/src" -mindepth 2 -maxdepth 2 -name .git | wc -l | tr -d ' ') repos in ~/src, none left in ~ or ~/.config"
}

# ---- check: read-only, prints the fix for each ✘ ----

# WORKTREE_ON_CREATE, base, Twigly script as bash/worktree.sh reads them from ~/external (shell env ignored)
wt_settings() { env -u WORKTREE_ON_CREATE -u WORKTREE_BASE -u TWIGLY_SCRIPT "$DOT/bash/worktree.sh" --settings; }

check() {
    local t on base twigly n tt="$HOME/external/twigly.toml" log="$HOME/.cache/herdr-pick/worktree.log"
    { read -r on; read -r base; read -r twigly; } < <(wt_settings)
    hd "Dependencies (DEPS in setup.sh)"
    deps_check || bad "missing dependencies" "$DOT/setup.sh deps"
    python3 "$MDGEN" node-check 2>/dev/null && ok "mdgen node helpers (npm install)" || bad "mdgen node helpers not installed (mermaid, math, email)" "$DOT/setup.sh node"
    [ -x "$twigly" ] && ok "Twigly script  $(tl "$twigly")" || bad "Twigly script missing: $twigly" "$DOT/setup.sh apps twigly"

    hd "Prompts"
    sudo_cache_ok && ok "sudo password cached 60 min, all terminals ($SUDO_CACHE)" ||
        bad "sudo asks again every 5 min and in every tab" "$DOT/setup.sh sudo-cache"

    hd "Repos (~/src/<repo>, CONVENTIONS.md)"
    repos_check

    hd "One setup script"
    local rogue; rogue=$(rogue_scripts)
    [ -z "$rogue" ] && ok "setup.sh is the only setup/install script" || bad "other setup scripts (fold into setup.sh): $(echo $rogue)"

    hd "Build"
    if [ ! -x "$BIN" ]; then
        bad "herdr-pick not built" "$DOT/setup.sh build"
    elif stale; then
        bad "herdr-pick older than its source" "$DOT/setup.sh build  (prefix+w also rebuilds it)"
    else
        ok "herdr-pick built  $(tl "$BIN")"
    fi

    hd "Symlinks + ~/external sesh tomls"
    links_check && ok "all ${#LINKS[@]} symlinks, ~/external/sesh.toml, ~/external/sesh-created.toml OK" ||
        bad "needs fixing" "$DOT/setup.sh fix"

    hd "Worktree on new space"
    if [ -f "$tt" ]; then
        n=$(grep -c '^\[\[repos\]\]' "$tt")
        ((n > 0)) && ok "~/external/twigly.toml  $n repos: $(sed -n 's/^name = "\(.*\)"/\1/p' "$tt" | paste -sd' ' -)" ||
            bad "~/external/twigly.toml has no [[repos]]" "add repos in the Twigly app"
    else
        bad "~/external/twigly.toml missing (worktree repo list)" "open Twigly.app once, add repos"
    fi
    if [[ $on == true ]]; then
        ok "WORKTREE_ON_CREATE=true  (prefix+n makes worktrees in $(tl "$base"))"
    else
        bad "WORKTREE_ON_CREATE is off (prefix+n makes a plain folder)" "echo 'export WORKTREE_ON_CREATE=true' >> ~/external/.bashrc"
    fi
    grep -q 'connect-herdr.sh new' "$DOT/herdr/config.toml" && ok "prefix+n bound in herdr/config.toml" || bad "prefix+n not bound" "check herdr/config.toml"

    if [ -f "$log" ]; then
        hd "Last worktree run ($(tl "$log"))"
        awk '/ ---- /{b=""} {b=b "  " $0 "\n"} END{printf "%s", b}' "$log"
    fi

    hd "How prefix+n makes worktrees"
    cat <<EOF
  prefix+n                        herdr/config.toml  -> sesh/connect-herdr.sh new
  type a new name, enter          sesh/bin/herdr-pick new (newspace.rs)
  bash/worktree.sh --hook NAME    exits 3 if WORKTREE_ON_CREATE != true -> plain folder
  pick repos (fzf)                list from ~/external/twigly.toml
  Twigly twigly-wt.sh create      -> $(tl "$base")/NAME/<repo>, branch NAME
  space opens there               saved to ~/external/sesh-created.toml
EOF
}

# ---- install: everything ----

install() {
    set -e
    dry || sudo_keepalive || exit 1   # one password prompt for the whole run
    hd "Dependencies"
    sudo_cache_ok || sudo_cache_fix
    deps_fix
    python3 "$MDGEN" node-check || run python3 "$MDGEN" node   # markdown node helpers (mermaid, math, email)
    run sudo ln -sf /Applications/Ghostty.app/Contents/MacOS/ghostty /usr/local/bin/ghostty
    hd "Symlinks"
    links_fix
    # Rosetta 2 for Intel-only apps on Apple silicon (oahd is its daemon)
    if [[ "$(uname -m)" == "arm64" ]] && ! pgrep -q oahd; then
        run sudo softwareupdate --install-rosetta --agree-to-license
    fi

    if command -v herdr >/dev/null; then
        hd "herdr plugins"
        for plugin in "$DOT"/herdr/plugins/*/; do try herdr plugin link "${plugin%/}"; done
        # unlink registered plugins whose folder is gone (they warn in `herdr plugin list`)
        while read -r id path; do
            [ -n "$id" ] && [ ! -d "$path" ] && try herdr plugin unlink "$id"
        done < <(herdr plugin list 2>/dev/null | sed -n 's/^- \([^ ]*\).*\[local:\([^];]*\).*/\1 \2/p')

        hd "herdr prefix+w picker (herdr-pick)"
        build || warn "herdr-pick did not build (needs cargo: brew install rust). Retry: $DOT/setup.sh build"
        try herdr server reload-config
    fi

    # bansho, twigly, murmur: installed from their latest GitHub release, never built here
    hd "Apps"
    if ! dry && [ ! -t 0 ]; then
        echo "Non-interactive: skipped the apps. Run: $DOT/setup.sh apps"
    elif ask "Install/update bansho, twigly and murmur from GitHub releases now?"; then
        apps || warn "apps failed; re-run: $DOT/setup.sh apps"
    else
        echo "Skipped. Later: $DOT/setup.sh apps"
    fi

    hd "macOS settings"
    # menu bar never auto-hides (macOS 26+: AutoHideMenuBarOption 3 = Never overrides _HIHideMenuBar)
    run defaults write NSGlobalDomain _HIHideMenuBar -bool false
    run defaults write com.apple.controlcenter AutoHideMenuBarOption -int 3
    run osascript -e 'tell application "System Events" to set autohide menu bar of dock preferences to false'
    try killall ControlCenter Finder
    # "Displays have separate Spaces" off (needs logout/login)
    run defaults write com.apple.spaces spans-displays -bool true

    dry && { echo; echo "Plan only: nothing was changed. Run it: $DOT/setup.sh install"; return 0; }
    echo
    echo "Done. Backups (if any) are under: $BACKUP_PREFIX-*"
}

# ---- apps: bansho, twigly, murmur from the one GitHub release each repo's `make release` publishes ----
# Per app: unzip → xattr -cr → stop it → sudo swap /Applications/X.app → launch. All three are signed with
# one stable cert, so privacy grants survive updates; only on a signature change (first install) are stale
# grants reset and the System Settings panes opened. Each repo's `make install` calls `setup.sh apps ZIP`.

# name | owner/repo | zip | app | bundle id | privacy panes
APPS="
bansho|DanielBaker1994/dotfileApp|bansho.zip|bansho|dev.danielbaker.bansho|AllFiles ScreenCapture Accessibility
twigly|DanielBaker1994/twigly|Twigly.zip|Twigly|dev.twigly.app|
murmur|DanielBaker1994/murmur-youtube|dbVoiceAnywhere.zip|dbVoiceAnywhere|ai.pivotstudio.dbvoiceanywhere|Accessibility Microphone
"

# apps [bansho|twigly|murmur|FILE.zip ...]: none = all three, latest release
apps() (
    set -euo pipefail
    export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
    local GUI AGENTS="$HOME/Library/LaunchAgents" PANES=() FAILED=() WANT=() a w e
    GUI="gui/$(id -u)"
    die() { printf '\033[31msetup.sh apps: %s\033[0m\n' "$*" >&2; exit 1; }
    req() { codesign -d -r- "$1" 2>&1 | sed -n 's/^designated => //p' || true; }
    stop_app() {   # bansho's login agent has KeepAlive: boot it out first or launchd respawns it
        local pat="/$1.app/Contents/MacOS/" p
        if [ "$1" = bansho ]; then
            for p in "$AGENTS"/dev.danielbaker.{bansho,kitchen-sink,workspace-switcher}.*.plist; do
                [ -f "$p" ] && try launchctl bootout "$GUI" "$p"
            done
        fi
        try pkill -f "$pat"
        dry && return 0
        for _ in $(seq 30); do pgrep -f "$pat" >/dev/null || return 0; sleep 0.1; done
        try pkill -9 -f "$pat"; sleep 0.3
    }
    version() { /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$1/Contents/Info.plist" 2>/dev/null || true; }
    install_one() {
        local name=$1 repo=$2 asset=$3 app=$4 bid=$5 panes=$6 zip=$7
        local dst="/Applications/$app.app" tmp old="" new="" want="" got hook=0 p f
        local url="https://github.com/$repo/releases/latest/download/$asset"
        printf '\n\033[1;36m== %s ==\033[0m\n' "$name"
        tmp="$(mktemp -d)"
        if [ -z "$zip" ]; then
            zip="$tmp/$asset"
            run curl -fsSL --retry 3 --retry-all-errors -o "$zip" "$url" || { FAILED+=("$url"); rm -rf "$tmp"; return 0; }
        fi
        run ditto -x -k "$zip" "$tmp"
        dry || [ -d "$tmp/$app.app" ] || die "$zip has no $app.app"
        run xattr -cr "$tmp/$app.app"   # quarantine: the builds are not notarized
        if ! dry; then
            new="$(req "$tmp/$app.app")"; old="$([ -e "$dst" ] && req "$dst" || true)"; want="$(version "$tmp/$app.app")"
            [ -x "$tmp/$app.app/Contents/Resources/setup.sh" ] && hook=1
        elif [ -x "$dst/Contents/Resources/setup.sh" ]; then hook=1   # plan: judge by the installed copy
        fi
        stop_app "$app"
        dry || ! pgrep -f "/$app.app/Contents/MacOS/" >/dev/null || die "$app is still running; quit it and re-run"
        # flush the old bundle completely, and prove it is gone before the new one goes in
        if [ -e "$dst" ]; then
            run sudo rm -rf "$dst"
            dry || [ ! -e "$dst" ] || die "could not remove $dst"
        fi
        run sudo mv "$tmp/$app.app" "$dst"
        rm -rf "$tmp"
        if ! dry; then
            got="$(version "$dst")"
            [ -n "$got" ] && [ "$got" = "$want" ] || die "$dst is not the new build (want $want, got ${got:-nothing})"
            ok "installed $app $got"
        fi
        if ((hook)); then   # the app's own install steps (CONVENTIONS.md): links, login items, launch
            run "$dst/Contents/Resources/setup.sh" install
        else
            case "$name" in
            bansho)
                # its config: ~/.config/bansho/commands.toml rebuilt from the new app + ~/.config/bansho-local
                run "$dst/Contents/Resources/bin/setup-home.sh" app "$dst" || warn "bansho config not rebuilt: retry the line above"
                for p in kitchen-sink workspace-switcher; do   # the app's earlier names
                    for f in "$AGENTS/dev.danielbaker.$p".*.plist; do [ -e "$f" ] && run rm -f "$f"; done
                    [ -e "/Applications/$p.app" ] && run sudo rm -rf "/Applications/$p.app"
                done
                run mkdir -p "$AGENTS"   # login item: the quick agent (Hyper+S / Hyper+X)
                run cp "$dst/Contents/Resources/config/launchd/$bid.quick.plist" "$AGENTS/$bid.quick.plist"
                run sed -i '' "s|__APP__|$dst|g" "$AGENTS/$bid.quick.plist"
                run launchctl bootstrap "$GUI" "$AGENTS/$bid.quick.plist" || run launchctl load "$AGENTS/$bid.quick.plist"
                run open -n -g "$dst" ;;   # -n: else LaunchServices just re-activates the quick agent
            *)
                dry || warn "$app has no Contents/Resources/setup.sh (older build): only launching it"
                run open -g "$dst" ;;
            esac
        fi
        if [ "$new" != "$old" ]; then   # grants are keyed to the signature; stale ones fail silently
            try tccutil reset All "$bid"
            for p in $panes; do PANES+=("$app|$p"); done
        fi
    }

    for a in "$@"; do
        case "$a" in
        bansho|twigly|murmur) WANT+=("$a|") ;;
        *.zip)
            [ -f "$a" ] || die "no such file: $a"
            case "$(basename "$a")" in   # browsers may add " (1)"
                bansho*) WANT+=("bansho|$a") ;; Twigly*) WANT+=("twigly|$a") ;;
                dbVoiceAnywhere*) WANT+=("murmur|$a") ;;
                *) die "$a is not bansho.zip, Twigly.zip or dbVoiceAnywhere.zip" ;;
            esac ;;
        *) die "unknown argument: $a (bansho | twigly | murmur | FILE.zip)" ;;
        esac
    done
    [ "${#WANT[@]}" -gt 0 ] || WANT=("bansho|" "twigly|" "murmur|")
    [ "$(id -u)" != 0 ] || die "run as yourself — it asks for the password itself"
    dry || sudo_keepalive || die "sudo failed"

    for w in "${WANT[@]}"; do
        IFS='|' read -r name repo asset app bid panes <<<"$(grep "^${w%%|*}|" <<<"$APPS")"
        install_one "$name" "$repo" "$asset" "$app" "$bid" "$panes" "${w#*|}"
    done
    if [ "${#PANES[@]}" -gt 0 ]; then
        printf '\n\033[1;36m== permissions (once — they survive updates) ==\033[0m\n'
        for e in "${PANES[@]}"; do
            echo "  Turn ON ${e%%|*} in the Privacy & Security pane that just opened (${e#*|})."
            echo "    Not listed? Drag it in from the Finder window."
            run open "x-apple.systempreferences:com.apple.preference.security?Privacy_${e#*|}"
            run open -R "/Applications/${e%%|*}.app"
            if [ -t 0 ] && [ "${YES_ALL:-0}" != 1 ]; then read -r -p "    Enter when done… " _ || true; fi
        done
    fi
    if [ "${#FAILED[@]}" -gt 0 ]; then
        printf '\n\033[31mNot installed. Open each link in your browser, then: %s apps ~/Downloads/<file>.zip\033[0m\n' "$DOT/setup.sh"
        printf '  %s\n' "${FAILED[@]}"
        exit 1
    fi
)

# ---- remote: OSC 52 clipboard for vim on a box you ssh into (vim-tiny is fine; whole lines only) ----
# Test on the box: echo hello | ~/bin/clip, then Cmd-V on the Mac. Safe to run twice.
remote_clip() {
    ssh "$1" 'sh -s' <<'REMOTE'
mkdir -p ~/bin
cat > ~/bin/clip <<'CLIP'
#!/bin/sh
printf '\033]52;c;%s\a' "$(base64 | tr -d '\n')" > /dev/tty
CLIP
chmod +x ~/bin/clip
grep -q '~/bin/clip' ~/.vimrc 2>/dev/null || cat >> ~/.vimrc <<'VIMRC'
nnoremap yy  yy:silent '[,']w !~/bin/clip<CR>:redraw!<CR>
nnoremap Y   yy:silent '[,']w !~/bin/clip<CR>:redraw!<CR>
nnoremap yip yip:silent '[,']w !~/bin/clip<CR>:redraw!<CR>
nnoremap yap yap:silent '[,']w !~/bin/clip<CR>:redraw!<CR>
vnoremap y   y:silent '[,']w !~/bin/clip<CR>:redraw!<CR>
nnoremap gy  :silent '[,']w !~/bin/clip<CR>:redraw!<CR>
VIMRC
echo "clipboard ready: ~/bin/clip + ~/.vimrc yank maps"
REMOTE
}

# ---- interactive: check, then ask about each fix ----

interactive() {
    check
    echo
    local t ext="$HOME/external/.bashrc"
    deps_check >/dev/null || ASK=1 deps_fix
    sudo_cache_ok || { ask "Cache the sudo password for 60 min in every terminal?" && sudo_cache_fix; }
    python3 "$MDGEN" node-check || { ask "npm install the markdown node helpers (mermaid, math, email; ~1 min)?" && python3 "$MDGEN" node; }
    links_check >/dev/null || { ask "Fix symlinks and ~/external toml files?" && links_fix; }
    { [ ! -x "$BIN" ] || stale; } && ask "Build herdr-pick?" && build
    if [[ $(wt_settings | head -1) == true ]]; then
        ask "prefix+n makes worktrees (on). Turn it off?" && for t in "$HOME/external/.bash_profile" "$ext"; do
            [ -f "$t" ] && sed -i '' -E '/^[[:space:]]*(export[[:space:]]+)?WORKTREE_ON_CREATE=/d' "$t"
        done
    else
        ask "Make Twigly worktrees when prefix+n creates a space?" && echo 'export WORKTREE_ON_CREATE=true' >>"$ext"
    fi
    ask "Run the full install too (brew fonts, herdr plugins, apps, macOS tweaks)?" && install
    echo "Done. Re-check any time: ./setup.sh check"
}

[ "${1:-}" = -y ] && { export YES_ALL=1; shift; }
case "${1:-}" in
    "") if [ -t 0 ]; then interactive; else install; fi ;;
    install) install ;;
    plan) shift; export DRY=1; if [ "${1:-}" = apps ]; then shift; apps "$@"; else install; fi ;;
    check) check ;;
    fix) links_fix ;;
    build) build ;;
    deps) deps_fix ;;
    sudo-cache) sudo_cache_fix ;;
    apps) shift; apps "$@" ;;
    remote) [ -n "${2:-}" ] || { echo "usage: ./setup.sh remote HOST" >&2; exit 2; }; remote_clip "$2" ;;
    test) shift; python3 "$MDGEN" test "$@" ;;
    node) python3 "$MDGEN" node ;;
    *) sed -n '2,16p' "$0" >&2; exit 2 ;;
esac
