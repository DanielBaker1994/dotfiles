#!/usr/bin/env bash

# ---------------------------------------------------------------------------
# Dotfiles deployment for this Mac.
# Symlinks every managed config into place, installs font/tooling deps, and
# applies the macOS system tweaks the setup depends on.
#
# Safe to re-run: existing symlinks are replaced, real files are backed up to
# /tmp/backup_configs_<timestamp>. Does not uninstall anything.
#
# Requires: brew, sudo (for the ghostty bin symlink).
# ---------------------------------------------------------------------------

set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" &>/dev/null && pwd)

BACKUP_PREFIX="${BACKUP_PREFIX:-/tmp/backup_configs}"
. "$SCRIPT_DIR/symlinks.sh"

case "${1:-}" in
    validate|--validate|check)
        case "${2:-}" in
            --check|check) validate_sym_links check ;;
            --fix|fix)     validate_sym_links fix ;;
            *)             validate_sym_links prompt ;;
        esac
        exit $?
        ;;
    --fix|fix)
        validate_sym_links fix
        exit $?
        ;;
    ""|--install|install)
        ;;
    *)
        printf 'Usage: %s [validate [--check|--fix]]\n' "$0" >&2
        exit 2
        ;;
esac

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
    for plugin in "$SCRIPT_DIR"/herdr/plugins/*/; do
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
    if ! "$SCRIPT_DIR/sesh/build-herdr-pick.sh"; then
        echo "WARNING: herdr-pick did not build (needs cargo — brew install rust)." >&2
        echo "         prefix+w will show an error until it builds:" >&2
        echo "         $SCRIPT_DIR/sesh/build-herdr-pick.sh" >&2
    fi

    herdr server reload-config >/dev/null || true
fi

# ---------------------------------------------------------------------------
# Personal apps: murmur-youtube and twigly download prebuilt releases; bansho is built.
# Each is cloned over public HTTPS (no SSH key needed on a fresh machine) or
# fast-forwarded if already present, then you are PROMPTED whether to build +
# install it (default: no). Nothing is installed without a "y".
# Non-interactive runs (no tty) clone/update only and print the command.
# ---------------------------------------------------------------------------
# setup_app <name> <repo-url> <dir> <install-cmd> <notes>
setup_app() {
    local name="$1" repo="$2" dir="$3" cmd="$4" notes="$5" reply

    echo
    echo "==> Ensuring $name is cloned at $dir..."
    if [ -d "$dir/.git" ]; then
        git -C "$dir" pull --ff-only ||
            echo "WARNING: could not update $dir (local changes or offline) — left as is." >&2
    elif [ -e "$dir" ]; then
        echo "WARNING: $dir exists but is not a git repo — skipping $name." >&2
        return 0
    else
        mkdir -p "$(dirname "$dir")"
        git clone "$repo" "$dir" ||
            echo "WARNING: clone failed (network/proxy?). Retry: git clone $repo $dir" >&2
    fi
    [ -d "$dir/.git" ] || return 0

    [ -z "$notes" ] || printf '\n%s\n' "$notes"
    printf '%s\n' "Permissions: macOS may not list $name automatically. In System Settings >" \
        "Privacy & Security (Accessibility / Microphone / Screen Recording as prompted)," \
        "if it is missing, click + and add it from /Applications, then quit and relaunch it."
    if [ -t 0 ]; then
        read -r -p "Install $name now ($cmd)? [y/N] " reply || reply=""
        case "$reply" in
            [yY]*)
                (cd "$dir" && eval "$cmd") ||
                    echo "WARNING: $name install failed — retry: cd $dir && $cmd" >&2
                ;;
            *) echo "Skipped $name. Later: cd $dir && $cmd" ;;
        esac
    else
        echo "Non-interactive: skipped $name install. Run: cd $dir && $cmd"
    fi
}

# setup_release <name> <owner/repo> <zip-asset> <app-name> [post-install-cmd]
# Prompted download of the prebuilt app from the latest GitHub release
# (curl over public HTTPS: no toolchain, no gh login, no quarantine flag).
setup_release() {
    local name="$1" repo="$2" asset="$3" app="$4" post="${5:-}" reply tmp
    echo
    if [ -d "/Applications/$app.app" ]; then
        echo "==> $name already installed in /Applications (re-run to update)."
    fi
    printf '%s\n' "Permissions: grant Accessibility / Microphone as prompted in System Settings >" \
        "Privacy & Security; if $name is missing, click + and add it from /Applications."
    if [ -t 0 ]; then
        read -r -p "Download and install $name from GitHub releases? [y/N] " reply || reply=""
    else
        reply=n
    fi
    case "$reply" in
        [yY]*)
            tmp="$(mktemp -d)"
            if curl -fL "https://github.com/$repo/releases/latest/download/$asset" -o "$tmp/$asset" &&
                ditto -x -k "$tmp/$asset" "$tmp" &&
                rm -rf "/Applications/$app.app" &&
                cp -R "$tmp/$app.app" /Applications/ &&
                xattr -cr "/Applications/$app.app"; then
                [ -z "$post" ] || eval "$post"
                echo "Installed /Applications/$app.app"
            else
                echo "WARNING: $name install failed — see https://github.com/$repo/releases" >&2
            fi
            rm -rf "$tmp"
            ;;
        *) echo "Skipped $name. Releases: https://github.com/$repo/releases" ;;
    esac
}

setup_release murmur-youtube DanielBaker1994/murmur-youtube dbVoiceAnywhere.zip dbVoiceAnywhere
echo "  After install: enable dbVoiceAnywhere under Accessibility, quit and relaunch. Hold Right Option and talk."

# bansho's README: ONE install command, ./INSTALL.sh (checks the Mac, brew deps,
# configs, compiles, grants permissions, loads the jira poll agent). Its
# settings live in this same checkout, so it belongs at ~/.config/bansho.
setup_app bansho \
    "https://github.com/DanielBaker1994/dotfileApp.git" \
    "${BANSHO_DIR:-$HOME/.config/bansho}" \
    "./INSTALL.sh && make install" \
    "bansho (command palette / settings hub): INSTALL.sh sets up brew deps, config links,
  borders and the first build; make install then builds the self-contained,
  signed app into /Applications/bansho.app. Needs Screen Recording (enable it in
  the pane that opens) and Accessibility for the Hyper hotkeys."

setup_release twigly DanielBaker1994/twigly Twigly.zip Twigly \
    'mkdir -p "$HOME/.local/bin" && ln -sf /Applications/Twigly.app/Contents/Resources/twigly-wt.sh "$HOME/.local/bin/twigly"'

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