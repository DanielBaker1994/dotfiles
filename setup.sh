#!/usr/bin/env bash
# setup.sh: the one setup script for this repo.
#   ./setup.sh          interactive: runs check, then asks before fixing each thing that's wrong
#   ./setup.sh install  everything, no questions: symlinks, brew deps, herdr plugins, build, apps, macOS tweaks
#   ./setup.sh check    read-only: tools, build, symlinks, ~/external toml files, worktree setting, prefix+n flow
#   ./setup.sh fix      repair symlinks and create missing ~/external toml placeholders
#   ./setup.sh build    build herdr-pick (sesh/bin/herdr-pick; prefix+w also rebuilds it when stale)
set -uo pipefail
SL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BACKUP_PREFIX="${BACKUP_PREFIX:-/tmp/backup_configs}"

# ---- symlinks ----

command -v ok   >/dev/null 2>&1 || ok()   { printf '\033[32m  \342\234\224 %s\033[0m\n' "$*"; }
command -v fail >/dev/null 2>&1 || fail() { printf '\033[31m  \342\234\230 %s\033[0m\n' "$*"; }
command -v warn >/dev/null 2>&1 || warn() { printf '\033[33m  ! %s\033[0m\n' "$*"; }
command -v step >/dev/null 2>&1 || step() { printf '\n\033[1;36m== %s\033[0m\n' "$*"; }
command -v info >/dev/null 2>&1 || info() { printf '\033[2m    %s\033[0m\n' "$*"; }

_sl_manifest() {
    printf '%s\n' \
        "$HOME/.bash_profile|$SL_DIR/bash/.bash_profile" \
        "$HOME/.bashrc|$SL_DIR/bash/.bashrc" \
        "$HOME/.inputrc|$SL_DIR/bash/.inputrc" \
        "$HOME/.tmux.conf|$SL_DIR/tmux/.tmux.conf" \
        "$HOME/.config/nvim|$SL_DIR/nvim" \
        "$HOME/.config/sesh|$SL_DIR/sesh" \
        "$HOME/.config/starship.toml|$SL_DIR/starship/starship.toml" \
        "$HOME/.config/herdr/config.toml|$SL_DIR/herdr/config.toml" \
        "$HOME/.config/lazygit/config.yml|$SL_DIR/lazygit/config.yml" \
        "$HOME/.config/ghostty|$SL_DIR/ghostty" \
        "$HOME/.config/git/config|$SL_DIR/git/config" \
        "$HOME/.config/aerospace/aerospace.toml|$SL_DIR/aerospace/aerospace.toml" \
        "$HOME/.config/borders/bordersrc|$SL_DIR/borders/bordersrc" \
        "$HOME/Library/Application Support/com.mitchellh.ghostty/config.ghostty|$SL_DIR/ghostty/config.ghostty" \
        "$HOME/.local/bin/apps-update|$SL_DIR/apps/apps-update.sh"
}

_sl_stale() {
    printf '%s\n' \
        "$HOME/.kitty" \
        "$HOME/.config/kitty" \
        "$HOME/tmux_connect.sh"
}

_sl_build_manifest() {
    MAN_TARGET=()
    MAN_SOURCE=()
    local line t s
    while IFS= read -r line; do
        t="${line%%|*}"
        s="${line#*|}"
        MAN_TARGET+=("$t")
        MAN_SOURCE+=("$s")
    done < <(_sl_manifest)
}

_sl_state() {
    local t="$1" s="$2" rt rs
    [ -e "$s" ] || { printf 'BROKEN'; return; }
    rt="$(cd "$t" 2>/dev/null && pwd -P)"
    rs="$(cd "$s" 2>/dev/null && pwd -P)"
    [ -n "$rt" ] && [ "$rt" = "$rs" ] && { printf 'OK'; return; }
    if [ -L "$t" ]; then
        [ "$(readlink "$t")" = "$s" ] && printf 'OK' || printf 'WRONG'
    elif [ -e "$t" ]; then
        printf 'CONFLICT'
    else
        printf 'MISSING'
    fi
}

_sl_repair() {
    local -a idx=("$@")
    [ "${#idx[@]}" -eq 0 ] && return 0
    local backup i t s rel
    backup="$BACKUP_PREFIX-$(date +%s)"
    mkdir -p "$backup"
    for i in "${idx[@]}"; do
        t="${MAN_TARGET[$i]}"; s="${MAN_SOURCE[$i]}"
        if [ ! -e "$s" ]; then warn "skip (source missing): ~${s#"$HOME"}"; continue; fi
        [ -L "$t" ] && rm "$t"
        if [ -e "$t" ]; then
            rel="${t#"$HOME"/}"
            mkdir -p "$backup/$(dirname "$rel")"
            mv "$t" "$backup/$rel"
            warn "backed up ~${t#"$HOME"} -> $backup/"
        fi
        mkdir -p "$(dirname "$t")"
        ln -s "$s" "$t"
        ok "~${t#"$HOME"} -> ~${s#"$HOME"}"
    done
}

_sl_remove_stale() {
    local st t
    while IFS= read -r t; do
        [ -L "$t" ] || continue
        st="$(readlink "$t")"
        case "$st" in
            "$SL_DIR"/*)
                [ -e "$t" ] && continue   # still valid
                rm "$t"
                warn "removed stale link ~${t#"$HOME"} -> ~${st#"$HOME"}"
                ;;
        esac
    done < <(_sl_stale)
}

# sesh/sesh.toml imports ~/external/sesh.toml, and sesh panics (breaking the
# herdr prefix+w picker) when an import is missing. Create an empty one if
# there is none; never touch an existing file or link (~/home_server's
# install.sh replaces it with a link to its sessions).
_sl_placeholders() {
    local f
    for f in "$HOME/external/sesh.toml" "$HOME/external/sesh-created.toml"; do
        [ -e "$f" ] || [ -L "$f" ] && continue
        mkdir -p "${f%/*}"
        printf '# machine-local sesh sessions (imported by ~/.dotfiles/sesh/sesh.toml)\n' >"$f"
        ok "created empty ~${f#"$HOME"} (sesh import target)"
    done
}

# AeroSpace reads ~/.aerospace.toml BEFORE ~/.config/aerospace/aerospace.toml,
# so a stray one silently shadows ours. Move it aside.
_sl_shadows() {
    local f="$HOME/.aerospace.toml" b
    { [ -e "$f" ] || [ -L "$f" ]; } || return 0
    [ "$(readlink "$f" 2>/dev/null)" = "$SL_DIR/aerospace/aerospace.toml" ] && return 0
    b="$BACKUP_PREFIX-shadow-$(date +%s)"; mkdir -p "$b"
    mv "$f" "$b/" && warn "moved shadowing ~/.aerospace.toml -> $b/"
}

# ~/.gitconfig used to be a symlink to this repo, so every machine got this
# repo's user.name/email. It is machine-local now (only aliases are shared, via
# ~/.config/git/config). If it is still a link into the repo, turn it into a
# real file with the same identity/credential settings, minus the aliases.
_sl_gitconfig_migrate() {
    local f="$HOME/.gitconfig"
    [ -L "$f" ] || return 0
    case "$(readlink "$f")" in "$SL_DIR"/*) ;; *) return 0 ;; esac
    local tmp; tmp="$(mktemp)"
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

validate_sym_links() {
    local mode="${1:-prompt}"
    _sl_build_manifest
    step "symlinks (.dotfiles)"
    info "repo = $SL_DIR"
    local i t s st f bad=0 total=0 stale=0
    local -a bad_idx=()
    for i in "${!MAN_TARGET[@]}"; do
        t="${MAN_TARGET[$i]}"; s="${MAN_SOURCE[$i]}"
        total=$((total + 1))
        st="$(_sl_state "$t" "$s")"
        case "$st" in
            OK)       printf '  \033[32m\342\234\224\033[0m %s \033[2m-> %s\033[0m\n' "~${t#"$HOME"}" "~${s#"$HOME"}" ;;
            MISSING)  printf '  \033[33m\302\267\033[0m %s  \033[2m(missing -> %s)\033[0m\n' "~${t#"$HOME"}" "~${s#"$HOME"}"; bad=$((bad + 1)); bad_idx+=("$i") ;;
            WRONG)    printf '  \033[31m\342\234\230\033[0m %s  \033[2m(points to %s, expected %s)\033[0m\n' "~${t#"$HOME"}" "$(readlink "$t")" "~${s#"$HOME"}"; bad=$((bad + 1)); bad_idx+=("$i") ;;
            CONFLICT) printf '  \033[31m\342\234\230\033[0m %s  \033[2m(real file/dir in the way)\033[0m\n' "~${t#"$HOME"}"; bad=$((bad + 1)); bad_idx+=("$i") ;;
            BROKEN)   printf '  \033[31m\342\234\230\033[0m %s  \033[2m(source missing: %s)\033[0m\n' "~${t#"$HOME"}" "~${s#"$HOME"}"; bad=$((bad + 1)) ;;
        esac
    done
    while IFS= read -r t; do
        [ -L "$t" ] || continue
        case "$(readlink "$t")" in
            "$SL_DIR"/*) [ -e "$t" ] || { printf '  \033[33m\342\232\240\033[0m %s  \033[2m(stale -> %s)\033[0m\n' "~${t#"$HOME"}" "$(readlink "$t")"; stale=$((stale + 1)); } ;;
        esac
    done < <(_sl_stale)

    for f in sesh.toml sesh-created.toml; do
        if [ -e "$HOME/external/$f" ]; then
            printf '  \033[32m\342\234\224\033[0m %s\n' "~/external/$f (sesh import target)"
        else
            printf '  \033[31m\342\234\230\033[0m %s  \033[2m(missing: sesh will panic; run --fix)\033[0m\n' "~/external/$f"
            bad=$((bad + 1))
        fi
    done

    if [ -e "$HOME/.aerospace.toml" ] || [ -L "$HOME/.aerospace.toml" ]; then
        printf '  \033[31m\342\234\230\033[0m %s  \033[2m(shadows our aerospace config; run --fix)\033[0m\n' "~/.aerospace.toml"
        bad=$((bad + 1))
    fi

    if [ "$bad" -eq 0 ] && [ "$stale" -eq 0 ]; then
        ok "all $total symlinks OK"
        return 0
    fi
    case "$mode" in
        check)
            fail "$bad to fix, $stale stale"
            return 1
            ;;
        fix)
            _sl_placeholders
            _sl_repair "${bad_idx[@]}"
            _sl_remove_stale
            _sl_shadows
            _sl_gitconfig_migrate
            return 0
            ;;
        *)
            if [ -t 0 ]; then
                printf '\n  Fix %d link(s) and remove %d stale? [y/N] ' "$bad" "$stale"
                read -r ans
                case "$ans" in
                    y|Y|yes|YES) _sl_placeholders; _sl_repair "${bad_idx[@]}"; _sl_remove_stale; _sl_gitconfig_migrate; return 0 ;;
                esac
            else
                warn "not a terminal — re-run with --fix to repair"
            fi
            return 1
            ;;
    esac
}

ensure_sym_links() {
    _sl_build_manifest
    local i st
    local -a bad=()
    for i in "${!MAN_TARGET[@]}"; do
        st="$(_sl_state "${MAN_TARGET[$i]}" "${MAN_SOURCE[$i]}")"
        [ "$st" = OK ] || bad+=("$i")
    done
    if [ "${#bad[@]}" -eq 0 ]; then
        ok "dotfile symlinks already correct"
    else
        _sl_repair "${bad[@]}"
    fi
    _sl_placeholders
    _sl_remove_stale
    _sl_shadows
    _sl_gitconfig_migrate
}

# ---- build: herdr-pick (offline first, network fallback) ----
build() {
    (
        set -e
        cd "$SL_DIR/sesh/herdr-pick"
        cargo build --release --offline || { echo "build: offline failed, retrying online" >&2; cargo build --release; }
        mkdir -p "$SL_DIR/sesh/bin"
        # copy then rename: overwriting in place keeps the inode and macOS kills the new build (signature cache)
        cp target/release/herdr-pick "$SL_DIR/sesh/bin/herdr-pick.new"
        mv -f "$SL_DIR/sesh/bin/herdr-pick.new" "$SL_DIR/sesh/bin/herdr-pick"
        echo "installed $SL_DIR/sesh/bin/herdr-pick"
    )
}

# ---- check: read-only, prints the fix for each ✘ ----
check() {
    bad() { printf '  \033[31m✘\033[0m %s  \033[2m→ %s\033[0m\n' "$1" "$2"; }
    hd() { printf '\n\033[1m%s\033[0m\n' "$1"; }
    hd "Tools"
    for t in herdr sesh zoxide fzf jq git cargo; do
        command -v "$t" >/dev/null && ok "$t" || bad "$t missing" "brew install $t"
    done
    [ -f "$HOME/external/.bashrc" ] && source "$HOME/external/.bashrc" >/dev/null 2>&1
    twigly="${TWIGLY_SCRIPT:-/Applications/Twigly.app/Contents/Resources/twigly-wt.sh}"
    [ -x "$twigly" ] && ok "Twigly script  ${twigly/#$HOME/\~}" || bad "Twigly script missing: $twigly" "install Twigly.app or set TWIGLY_SCRIPT in ~/external/.bashrc"

    hd "Build"
    bin="$SL_DIR/sesh/bin/herdr-pick"
    if [ ! -x "$bin" ]; then
        bad "herdr-pick not built" "$SL_DIR/setup.sh build"
    elif [ -n "$(find "$SL_DIR/sesh/herdr-pick/src" "$SL_DIR/sesh/herdr-pick/Cargo.toml" -newer "$bin" -print -quit)" ]; then
        bad "herdr-pick older than its source" "$SL_DIR/setup.sh build  (prefix+w also rebuilds it)"
    else
        ok "herdr-pick built  ~/.dotfiles/sesh/bin/herdr-pick"
    fi

    hd "Symlinks"
    if out=$(validate_sym_links check 2>&1); then
        ok "all symlinks OK"
    else
        grep -E '✘|·|⚠' <<<"$out"
        bad "symlinks need fixing" "$SL_DIR/setup.sh fix"
    fi

    hd "TOML files (~/external, machine-local)"
    for f in sesh.toml sesh-created.toml; do
        [ -e "$HOME/external/$f" ] && ok "~/external/$f" || bad "~/external/$f missing (sesh crashes)" "$SL_DIR/setup.sh fix"
    done
    tt="$HOME/external/twigly.toml"
    if [ -f "$tt" ]; then
        n=$(grep -c '^\[\[repos\]\]' "$tt")
        ((n > 0)) && ok "~/external/twigly.toml  $n repos: $(sed -n 's/^name = "\(.*\)"/\1/p' "$tt" | paste -sd' ' -)" ||
            bad "~/external/twigly.toml has no [[repos]]" "add repos in the Twigly app"
    else
        bad "~/external/twigly.toml missing (worktree repo list)" "open Twigly.app once, add repos"
    fi

    hd "Worktree on new space"
    base="${WORKTREE_BASE:-$HOME/jira}"
    on=$(cat "$HOME/external/.bash_profile" "$HOME/external/.bashrc" 2>/dev/null |
        sed -nE 's/^[[:space:]]*(export[[:space:]]+)?WORKTREE_ON_CREATE=//p' | tail -1 | tr -d "\"'")
    if [[ $on == true ]]; then
        ok "WORKTREE_ON_CREATE=true  (prefix+n makes worktrees in ${base/#$HOME/\~})"
    else
        bad "WORKTREE_ON_CREATE is off (prefix+n makes a plain folder)" "echo 'export WORKTREE_ON_CREATE=true' >> ~/external/.bashrc"
    fi
    grep -q 'connect-herdr.sh new' "$SL_DIR/herdr/config.toml" && ok "prefix+n bound in herdr/config.toml" || bad "prefix+n not bound" "check herdr/config.toml"

    if [ -f "$HOME/.cache/herdr-pick/worktree.log" ]; then
        hd "Last worktree run (~/.cache/herdr-pick/worktree.log)"
        awk '/ ---- /{b=""} {b=b "  " $0 "\n"} END{printf "%s", b}' "$HOME/.cache/herdr-pick/worktree.log"
    fi

    hd "How prefix+n makes worktrees"
    cat <<EOF
  prefix+n                        herdr/config.toml  -> sesh/connect-herdr.sh new
  type a new name, enter          sesh/bin/herdr-pick new (newspace.rs)
  bash/worktree.sh --hook NAME    exits 3 if WORKTREE_ON_CREATE != true -> plain folder
  pick repos (fzf)                list from ~/external/twigly.toml
  Twigly twigly-wt.sh create      -> ${base/#$HOME/\~}/NAME/<repo>, branch NAME
  space opens there               saved to ~/external/sesh-created.toml
EOF
}

# ---- install: everything ----
install() {
    set -e
    # One password prompt for the whole run (sudo is used below and by apps-update).
    . "$SL_DIR/bash/sudo-keepalive.sh"
    sudo_keepalive || exit 1

    # Ghostty CLI on PATH (idempotent; -f ignores "already exists")
    sudo ln -sf /Applications/Ghostty.app/Contents/MacOS/ghostty /usr/local/bin/ghostty

    ensure_sym_links

    # ---------------------------------------------------------------------------
    # Tooling / dependencies
    # ---------------------------------------------------------------------------
    echo
    echo "==> Ensuring homebrew packages are installed..."

    # Icon font for the terminal/tmux
    brew install --cask font-hack-nerd-font

    # poppler: pdftoppm rasterises the markdown PDF to PNG (EXTERNAL_BUILD_AND_OPEN_PDF)
    brew list poppler &>/dev/null || brew install poppler

    # Rosetta 2 (Apple silicon): lets Intel-only apps run (oahd is its daemon).
    if [[ "$(uname -m)" == "arm64" ]] && ! pgrep -q oahd; then
        sudo softwareupdate --install-rosetta --agree-to-license
    fi

    # herdr plugins: link every plugin under herdr/plugins (last, agent-tabs, copy-path, vim-nav).
    # The link lives in herdr's own state (~/.config/herdr/plugins.json), not a
    # symlink; re-linking an already linked plugin is harmless.
    if command -v herdr >/dev/null; then
        echo
        echo "==> Linking herdr plugins..."
        for plugin in "$SL_DIR"/herdr/plugins/*/; do
            if herdr plugin link "${plugin%/}" >/dev/null; then
                echo "Linked herdr plugin: ${plugin%/}"
            fi
        done
        # drop registered plugins whose folder is gone (their link lives in
        # plugins.json; stale entries warn in `herdr plugin list`)
        while read -r id path; do
            if [ -n "$id" ] && [ ! -d "$path" ] && herdr plugin unlink "$id" >/dev/null; then
                echo "Unlinked stale herdr plugin: $id"
            fi
        done < <(herdr plugin list 2>/dev/null |
                 sed -n 's/^- \([^ ]*\).*\[local:\([^];]*\).*/\1 \2/p')

        # prefix+w picker: the popup execs the prebuilt Rust binary (see
        # sesh/connect-herdr.sh — no fallback), so build it here.
        echo
        echo "==> Building the herdr prefix+w picker (herdr-pick)..."
        if ! build; then
            echo "WARNING: herdr-pick did not build (needs cargo — brew install rust)." >&2
            echo "         prefix+w will show an error until it builds:" >&2
            echo "         $SL_DIR/setup.sh build" >&2
        fi

        herdr server reload-config >/dev/null || true
    fi

    # ---------------------------------------------------------------------------
    # Personal apps: bansho, twigly, murmur (dbVoiceAnywhere). Never built here:
    # apps/apps-update.sh installs each from the latest GitHub release (made with
    # `make release` in the app repo). Re-run `apps-update` any time to update.
    # ---------------------------------------------------------------------------
    if [ -t 0 ]; then
        read -r -p "Install/update bansho, twigly and murmur from GitHub releases now? [y/N] " reply || reply=""
        case "$reply" in
            [yY]*) "$SL_DIR/apps/apps-update.sh" || echo "WARNING: apps-update failed — re-run: apps-update" >&2 ;;
            *) echo "Skipped. Later: apps-update" ;;
        esac
    else
        echo "Non-interactive: skipped the apps. Run: apps-update"
    fi

    # ---------------------------------------------------------------------------
    # System tweaks (idempotent)
    # ---------------------------------------------------------------------------
    echo
    echo "==> Applying macOS system tweaks..."

    # Keep the native menu bar visible. macOS 26+: System Settings > Control
    # Center > "Automatically hide and show the menu bar" = Never. The legacy
    # _HIHideMenuBar key alone is NOT enough — the controlcenter
    # AutoHideMenuBarOption (0=Always … 3=Never) overrides it.
    defaults write NSGlobalDomain _HIHideMenuBar -bool false
    defaults write com.apple.controlcenter AutoHideMenuBarOption -int 3
    osascript -e 'tell application "System Events" to set autohide menu bar of dock preferences to false'
    killall ControlCenter Finder 2>/dev/null || true

    # "Displays have separate Spaces" off (spans-displays = 1): makes every monitor
    # share one set of workspaces. Requires logout/login to take effect.
    defaults write com.apple.spaces spans-displays -bool true

    echo
    echo "Done. Backups (if any) are under: $BACKUP_PREFIX-*"
}

# ---- interactive: check, then ask about each fix ----
ask() { local a; read -rp "$1 [y/N] " a; [[ $a == [yY]* ]]; }
interactive() {
    check
    echo
    local missing=() t
    for t in herdr sesh zoxide fzf jq git cargo; do command -v "$t" >/dev/null || missing+=("$t"); done
    ((${#missing[@]})) && ask "brew install ${missing[*]}?" && brew install "${missing[@]}"
    validate_sym_links check >/dev/null 2>&1 || { ask "Fix symlinks and ~/external toml files?" && validate_sym_links fix; }
    local bin="$SL_DIR/sesh/bin/herdr-pick"
    if [ ! -x "$bin" ] || [ -n "$(find "$SL_DIR/sesh/herdr-pick/src" -newer "$bin" -print -quit)" ]; then
        ask "Build herdr-pick?" && build
    fi
    local ext="$HOME/external/.bashrc"
    if grep -q '^export WORKTREE_ON_CREATE=true' "$ext" 2>/dev/null; then
        ask "prefix+n makes worktrees (on). Turn it off?" && sed -i '' '/^export WORKTREE_ON_CREATE=true/d' "$ext"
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
    fix) validate_sym_links fix ;;
    build) build ;;
    *) sed -n '2,7p' "$0" >&2; exit 2 ;;
esac
