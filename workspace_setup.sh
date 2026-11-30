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
# murmur-youtube (dbVoiceAnywhere push-to-talk dictation, native macOS)
# Cloned over public HTTPS (no auth/SSH key needed on a fresh work machine).
# `git clone` writes the remote exactly as:
#   [remote "origin"] url = https://github.com/DanielBaker1994/murmur-youtube
#                     fetch = +refs/heads/*:refs/remotes/origin/*
# Only clones/updates the source; building is manual (see the hints below).
# ---------------------------------------------------------------------------
MURMUR_REPO="https://github.com/DanielBaker1994/murmur-youtube"
MURMUR_DIR="${MURMUR_DIR:-$HOME/.config/murmur-youtube}"

echo
echo "==> Ensuring murmur-youtube is cloned at $MURMUR_DIR..."
if [ -d "$MURMUR_DIR/.git" ]; then
    # Already installed: fast-forward only, never clobber local work.
    git -C "$MURMUR_DIR" pull --ff-only ||
        echo "WARNING: could not update $MURMUR_DIR (local changes or offline) — left as is." >&2
elif [ -e "$MURMUR_DIR" ]; then
    echo "WARNING: $MURMUR_DIR exists but is not a git repo — skipping clone." >&2
else
    mkdir -p "$(dirname "$MURMUR_DIR")"
    git clone "$MURMUR_REPO" "$MURMUR_DIR" ||
        echo "WARNING: clone failed (network/proxy?). Retry: git clone $MURMUR_REPO $MURMUR_DIR" >&2
fi

if [ -d "$MURMUR_DIR/.git" ]; then
    cat <<EOF

murmur-youtube first-time setup (manual, one time):
  1. cd $MURMUR_DIR && make install
       needs Xcode command line tools (xcode-select --install) and swift;
       builds, signs, copies to /Applications and launches.
       Keep this checkout OUT of iCloud-synced ~/Desktop / ~/Documents.
  2. System Settings > Privacy & Security > Accessibility: enable dbVoiceAnywhere,
     then quit and relaunch the app. (Microphone is prompted on first dictation.)
  3. Hold Right Option and talk. If another dictation app owns that key,
     change the hotkey in the app's settings (Right Option / fn / Right Command).
  If a permission gets wedged:
     tccutil reset Accessibility ai.pivotstudio.dbvoiceanywhere
     tccutil reset Microphone   ai.pivotstudio.dbvoiceanywhere
EOF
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