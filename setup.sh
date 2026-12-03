#!/usr/bin/env bash
# setup.sh: the one setup script for this repo.
#   ./setup.sh          interactive: runs check, then asks before fixing each thing that's wrong
#   ./setup.sh install  everything, no questions: symlinks, brew deps, herdr plugins, build, apps, macOS tweaks
#   ./setup.sh check    read-only: tools, build, symlinks, ~/external files, worktree setting, prefix+n flow
#   ./setup.sh fix      repair symlinks and create missing ~/external toml placeholders
#   ./setup.sh build    build herdr-pick (sesh/bin/herdr-pick; prefix+w also rebuilds it when stale)
#   ./setup.sh node     npm install the markdown node helpers (output on screen, also ~/.local/share/markdown_generator/npm-install.log)
#   ./setup.sh test     markdown regression check: mdgen.py test (--update records a new baseline)
set -uo pipefail
DOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BACKUP_PREFIX="${BACKUP_PREFIX:-/tmp/backup_configs}"
BIN="$DOT/sesh/bin/herdr-pick"
TOOLS=(herdr sesh zoxide fzf jq git cargo)
# markdown <leader>mdo/mdp/mde/mdc: command|brew formula (node deps + Chrome: mermaid, math, email)
MD_TOOLS=("python3|python" "pandoc|pandoc" "weasyprint|weasyprint" "pdftoppm|poppler" "magick|imagemagick" "node|node")
CHROME="/Applications/Google Chrome.app"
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
    ".local/bin/apps-update|apps/apps-update.sh"
)
STALE_LINKS=(.kitty .config/kitty tmux_connect.sh)
# sesh/sesh.toml imports these; sesh panics (breaking prefix+w) when one is missing
SESH_TOMLS=("$HOME/external/sesh.toml" "$HOME/external/sesh-created.toml")

ok() { printf '\033[32m  ✔ %s\033[0m\n' "$1"; }
bad() { printf '  \033[31m✘\033[0m %s%s\n' "$1" "${2:+$(printf '  \033[2m→ %s\033[0m' "$2")}"; }
warn() { printf '\033[33m  ! %s\033[0m\n' "$1"; }
hd() { printf '\n\033[1m%s\033[0m\n' "$1"; }
ask() { local a; read -rp "$1 [y/N] " a; [[ $a == [yY]* ]]; }
tl() { printf '%s' "${1/#"$HOME"/\~}"; }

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
    rm "$f" && mv "$tmp" "$f"
    git config -f "$f" --remove-section alias 2>/dev/null
    git config -f "$f" --remove-section filter.lfs 2>/dev/null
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
        [ -L "$t" ] && rm "$t"
        if [ -e "$t" ]; then
            rel="${t#"$HOME"/}"
            mkdir -p "$backup/$(dirname "$rel")"
            mv "$t" "$backup/$rel"
            warn "backed up $(tl "$t") -> $backup/"
        fi
        mkdir -p "$(dirname "$t")"
        ln -s "$s" "$t"
        ok "$(tl "$t") -> $(tl "$s")"
    done
    while IFS= read -r t; do rm "$t" && warn "removed stale link $(tl "$t")"; done < <(stale_links)
    # never touch an existing file or link (~/home_server links its own sessions here)
    for t in "${SESH_TOMLS[@]}"; do
        [ -e "$t" ] || [ -L "$t" ] && continue
        mkdir -p "${t%/*}"
        printf '# machine-local sesh sessions (imported by ~/.dotfiles/sesh/sesh.toml)\n' >"$t"
        ok "created empty $(tl "$t") (sesh import target)"
    done
    if shadowed; then
        mkdir -p "$backup" && mv "$HOME/.aerospace.toml" "$backup/" && warn "moved shadowing ~/.aerospace.toml -> $backup/"
    fi
    gitconfig_migrate
    links_check >/dev/null && ok "all ${#LINKS[@]} symlinks OK"
}

# ---- build: herdr-pick (offline first, network fallback) ----

stale() {
    [ -n "$(find "$DOT/sesh/herdr-pick/src" "$DOT/sesh/herdr-pick/Cargo.toml" "$DOT/sesh/herdr-pick/Cargo.lock" \
        -newer "$BIN" -print -quit 2>/dev/null)" ]
}

build() {
    (
        set -e
        cd "$DOT/sesh/herdr-pick"
        cargo build --release --offline || { echo "build: offline failed, retrying online" >&2; cargo build --release; }
        mkdir -p "${BIN%/*}"
        # copy then rename: overwriting in place keeps the inode and macOS kills the new build (signature cache)
        cp target/release/herdr-pick "$BIN.new"
        mv -f "$BIN.new" "$BIN"
        echo "installed $BIN"
    )
}

# ---- check: read-only, prints the fix for each ✘ ----

# WORKTREE_ON_CREATE, base, Twigly script as bash/worktree.sh reads them from ~/external (shell env ignored)
wt_settings() { env -u WORKTREE_ON_CREATE -u WORKTREE_BASE -u TWIGLY_SCRIPT "$DOT/bash/worktree.sh" --settings; }

check() {
    local t on base twigly n tt="$HOME/external/twigly.toml" log="$HOME/.cache/herdr-pick/worktree.log"
    { read -r on; read -r base; read -r twigly; } < <(wt_settings)
    hd "Tools"
    for t in "${TOOLS[@]}"; do
        command -v "$t" >/dev/null && ok "$t" || bad "$t missing" "brew install $t"
    done
    [ -x "$twigly" ] && ok "Twigly script  $(tl "$twigly")" || bad "Twigly script missing: $twigly" "install Twigly.app or set TWIGLY_SCRIPT in ~/external/.bashrc"

    hd "Markdown (<leader>mdo / mdp / mde / mdc)"
    for t in "${MD_TOOLS[@]}"; do
        command -v "${t%%|*}" >/dev/null && ok "${t%%|*}" || bad "${t%%|*} missing" "brew install ${t#*|}"
    done
    [ -d "$CHROME" ] && ok "Google Chrome (mermaid, email)" || bad "Google Chrome missing" "brew install --cask google-chrome"
    python3 "$MDGEN" node-check && ok "node helpers (npm install)" || bad "node helpers not installed (mermaid, math, email)" "$DOT/setup.sh node"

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
    # one sudo password prompt for the whole run (apps-update reuses it)
    . "$DOT/bash/sudo-keepalive.sh"
    sudo_keepalive || exit 1
    sudo ln -sf /Applications/Ghostty.app/Contents/MacOS/ghostty /usr/local/bin/ghostty
    links_fix

    echo
    echo "==> Ensuring homebrew packages are installed..."
    brew install --cask font-hack-nerd-font
    brew list poppler &>/dev/null || brew install poppler # pdftoppm for the markdown PDF preview
    python3 "$MDGEN" node   # markdown node helpers (mermaid, math, email)
    # Rosetta 2 for Intel-only apps on Apple silicon (oahd is its daemon)
    if [[ "$(uname -m)" == "arm64" ]] && ! pgrep -q oahd; then
        sudo softwareupdate --install-rosetta --agree-to-license
    fi

    if command -v herdr >/dev/null; then
        echo
        echo "==> Linking herdr plugins..."
        for plugin in "$DOT"/herdr/plugins/*/; do
            if herdr plugin link "${plugin%/}" >/dev/null; then echo "Linked herdr plugin: ${plugin%/}"; fi
        done
        # unlink registered plugins whose folder is gone (they warn in `herdr plugin list`)
        while read -r id path; do
            if [ -n "$id" ] && [ ! -d "$path" ] && herdr plugin unlink "$id" >/dev/null; then
                echo "Unlinked stale herdr plugin: $id"
            fi
        done < <(herdr plugin list 2>/dev/null | sed -n 's/^- \([^ ]*\).*\[local:\([^];]*\).*/\1 \2/p')

        echo
        echo "==> Building the herdr prefix+w picker (herdr-pick)..."
        build || echo "WARNING: herdr-pick did not build (needs cargo: brew install rust). Retry: $DOT/setup.sh build" >&2
        herdr server reload-config >/dev/null || true
    fi

    # bansho, twigly, murmur: installed from their latest GitHub release, never built here
    if [ ! -t 0 ]; then
        echo "Non-interactive: skipped the apps. Run: apps-update"
    elif ask "Install/update bansho, twigly and murmur from GitHub releases now?"; then
        "$DOT/apps/apps-update.sh" || echo "WARNING: apps-update failed; re-run: apps-update" >&2
    else
        echo "Skipped. Later: apps-update"
    fi

    echo
    echo "==> Applying macOS system tweaks..."
    # menu bar never auto-hides (macOS 26+: AutoHideMenuBarOption 3 = Never overrides _HIHideMenuBar)
    defaults write NSGlobalDomain _HIHideMenuBar -bool false
    defaults write com.apple.controlcenter AutoHideMenuBarOption -int 3
    osascript -e 'tell application "System Events" to set autohide menu bar of dock preferences to false'
    killall ControlCenter Finder 2>/dev/null || true
    # "Displays have separate Spaces" off (needs logout/login)
    defaults write com.apple.spaces spans-displays -bool true

    echo
    echo "Done. Backups (if any) are under: $BACKUP_PREFIX-*"
}

# ---- interactive: check, then ask about each fix ----

interactive() {
    check
    echo
    local missing=() t ext="$HOME/external/.bashrc"
    for t in "${TOOLS[@]}"; do command -v "$t" >/dev/null || missing+=("$t"); done
    for t in "${MD_TOOLS[@]}"; do command -v "${t%%|*}" >/dev/null || missing+=("${t#*|}"); done
    ((${#missing[@]})) && ask "brew install ${missing[*]}?" && brew install "${missing[@]}"
    [ -d "$CHROME" ] || { ask "Install Google Chrome (markdown mermaid + email)?" && brew install --cask google-chrome; }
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

case "${1:-}" in
    "") if [ -t 0 ]; then interactive; else install; fi ;;
    install) install ;;
    check) check ;;
    fix) links_fix ;;
    build) build ;;
    test) shift; python3 "$MDGEN" test "$@" ;;
    node) python3 "$MDGEN" node ;;
    *) sed -n '2,8p' "$0" >&2; exit 2 ;;
esac
