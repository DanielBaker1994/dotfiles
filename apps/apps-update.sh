#!/usr/bin/env bash
# apps-update — install or update bansho, twigly and murmur (dbVoiceAnywhere) from their
# GitHub releases. Nothing is built: each repo publishes ONE release (tag `latest`) with
# `make release`, signed with the same stable cert, so privacy grants survive updates.
#
#   apps-update                  all three
#   apps-update twigly murmur    just these (bansho | twigly | murmur)
#   apps-update --from DIR       use <asset>.zip files you already downloaded into DIR
#                                (for machines where curl to GitHub is blocked)
#
# Nothing to clone and no config to prepare: each app creates its own settings on first
# launch (bansho: ~/.config/bansho, and ~/.config/bansho-local when you first save a
# setting; twigly: ~/external/twigly.toml when you add a repo; murmur: macOS defaults).
#
# Asks for your password once (sudo -v, kept alive): replacing apps in /Applications and
# stopping stray processes. Per app: download → verify signature → stop it (and its
# login items) → swap /Applications/<App>.app → clear quarantine → app-specific setup
# → launch. Privacy panes open only when an app's signature changed (first install).
set -euo pipefail
export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

LSR=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
STATE="$HOME/Library/Application Support/apps-update"
GUI="gui/$(id -u)"

c()    { printf '\033[%sm%s\033[0m\n' "$1" "$2"; }
step() { printf '\n'; c '1;36' "== $* =="; }
ok()   { c 32 "  ✔ $*"; }
warn() { c 33 "  ! $*"; }
die()  { c 31 "apps-update: $*" >&2; exit 1; }

# ---- the apps ------------------------------------------------------------------------
# name | owner/repo | zip asset | app (in /Applications) | bundle id | privacy panes to grant
APPS="
bansho|DanielBaker1994/dotfileApp|bansho.zip|bansho|dev.danielbaker.bansho|AllFiles ScreenCapture Accessibility
twigly|DanielBaker1994/twigly|Twigly.zip|Twigly|dev.twigly.app|
murmur|DanielBaker1994/murmur-youtube|dbVoiceAnywhere.zip|dbVoiceAnywhere|ai.pivotstudio.dbvoiceanywhere|Accessibility Microphone
"

pane_name() {
    case "$1" in
        AllFiles) echo "Full Disk Access (covers Desktop / Documents / Downloads)" ;;
        ScreenCapture) echo "Screen Recording" ;;
        *) echo "$1" ;;
    esac
}

# Stop everything of an app. Login items first: bansho's quick agent has KeepAlive and
# launchd would respawn it mid-swap. Process patterns are built from variables, so this
# script's own command line never matches them.
stop_app() {
    local name="$1" app="$2" n p pids i pat
    if [ "$name" = bansho ]; then
        for n in bansho kitchen-sink workspace-switcher; do
            for p in "$HOME/Library/LaunchAgents/dev.danielbaker.$n".*.plist; do
                [ -f "$p" ] && launchctl bootout "$GUI" "$p" 2>/dev/null || true
            done
        done
    fi
    pat="/$app.app/Contents/MacOS/"
    pids="$(pgrep -f "$pat" || true; pgrep -f "/usr/bin/open -W .*/$app.app" || true)"
    [ -n "$pids" ] || return 0
    kill $pids 2>/dev/null || sudo -n kill $pids 2>/dev/null || true
    for i in $(seq 1 30); do pgrep -f "$pat" >/dev/null || break; sleep 0.1; done
    pids="$(pgrep -f "$pat" || true)"
    [ -z "$pids" ] || { kill -9 $pids 2>/dev/null || sudo -n kill -9 $pids 2>/dev/null || true; sleep 0.3; }
    ! pgrep -f "$pat" >/dev/null || die "could not stop $app"
    ok "stopped $app"
}

# App-specific setup after the swap.
post_install() {
    local name="$1" dst="$2" tmpl plist n p
    case "$name" in
    bansho)
        # leftovers of the app's earlier names
        for n in kitchen-sink workspace-switcher; do
            for p in "$HOME/Library/LaunchAgents/dev.danielbaker.$n".*.plist; do [ -f "$p" ] && rm -f "$p"; done
            for p in "/Applications/$n.app" "$HOME/Applications/$n.app"; do
                [ -e "$p" ] && { "$LSR" -u "$p" 2>/dev/null || true; sudo rm -rf "$p"; ok "removed old $p"; }
            done
        done
        # login item: the quick agent (Hyper+S / Hyper+X)
        tmpl="$dst/Contents/Resources/config/launchd/dev.danielbaker.bansho.quick.plist"
        plist="$HOME/Library/LaunchAgents/dev.danielbaker.bansho.quick.plist"
        [ -f "$tmpl" ] || die "bansho release has no login item template ($tmpl)"
        mkdir -p "$HOME/Library/LaunchAgents"
        sed "s|__APP__|$dst|g" "$tmpl" > "$plist"
        launchctl bootstrap "$GUI" "$plist" 2>/dev/null || launchctl load "$plist"
        ok "login item (Hyper+S / Hyper+X)"
        ;;
    twigly)
        mkdir -p "$HOME/.local/bin"
        ln -sfn "$dst/Contents/Resources/twigly-wt.sh" "$HOME/.local/bin/twigly"
        ok "CLI ~/.local/bin/twigly"
        ;;
    esac
}

PENDING_PANES=()   # "app|pane" pairs to grant at the end

install_one() {
    local name="$1" repo="$2" asset="$3" app="$4" bid="$5" panes="$6"
    local tmp src dst="/Applications/$app.app" req prev p
    step "$name"
    tmp="$(mktemp -d)"
    if [ -n "$FROM" ]; then
        [ -f "$FROM/$asset" ] || die "$FROM/$asset not found (download it from https://github.com/$repo/releases/latest)"
        cp "$FROM/$asset" "$tmp/$asset"
    else
        curl -fsSL --retry 2 "https://github.com/$repo/releases/latest/download/$asset" -o "$tmp/$asset" \
            || die "download failed: https://github.com/$repo/releases/latest/download/$asset
  (blocked network? download it in a browser and re-run: apps-update --from ~/Downloads $name)"
    fi
    ditto -x -k "$tmp/$asset" "$tmp/x"
    src="$tmp/x/$app.app"
    [ -d "$src" ] || die "$asset has no $app.app"
    codesign --verify --deep --strict "$src" || die "$asset: signature does not verify — not installing"
    ok "downloaded $app $(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$src/Contents/Info.plist" 2>/dev/null) (release: $(gh_ref "$repo" 2>/dev/null || echo '?'))"

    stop_app "$name" "$app"
    sudo rm -rf "$dst"
    [ ! -e "$dst" ] || die "could not remove the old $dst"
    sudo ditto "$src" "$dst"
    sudo chown -R "$(id -un):admin" "$dst"
    xattr -cr "$dst" 2>/dev/null || true      # quarantine: the builds are not notarized
    codesign --verify --deep --strict "$dst" || die "installed $dst does not verify"
    "$LSR" -f "$dst"
    rm -rf "$tmp"
    ok "installed $dst"
    post_install "$name" "$dst"
    if [ "$name" = bansho ]; then open -n -g "$dst"; else open -g "$dst"; fi
    ok "running"

    # Grants are keyed to the signature's designated requirement: unchanged → kept.
    req="$(codesign -d -r- "$dst" 2>&1 | sed -n 's/^designated => //p')"
    prev="$(cat "$STATE/$bid.req" 2>/dev/null || true)"
    if [ "$req" != "$prev" ]; then
        [ -n "$prev" ] && { tccutil reset All "$bid" >/dev/null 2>&1 || true; warn "signature changed — old grants cleared"; }
        mkdir -p "$STATE"; printf '%s' "$req" > "$STATE/$bid.req"
        for p in $panes; do PENDING_PANES+=("$app|$p"); done
    else
        ok "signature unchanged — privacy grants kept"
    fi
}

gh_ref() {   # "name — title" of the latest release, for the log line (best effort, public API)
    curl -fsS -m 5 "https://api.github.com/repos/$1/releases/latest" \
        | sed -n 's/.*"name": *"\([^"]*\)".*/\1/p' | head -1
}

grant_panes() {
    [ "${#PENDING_PANES[@]}" -gt 0 ] || return 0
    step "permissions (once per app — they survive updates)"
    local e app p
    for e in "${PENDING_PANES[@]}"; do
        app="${e%%|*}"; p="${e#*|}"
        echo "  Turn ON $app under Privacy & Security ▸ $(pane_name "$p")"
        echo "    (not listed? drag it in from the Finder window, or press + and pick /Applications/$app.app)"
        open "x-apple.systempreferences:com.apple.preference.security?Privacy_$p"
        open -R "/Applications/$app.app"
        if [ -t 0 ]; then read -r -p "    press Enter when done… " _ || true; fi
    done
    echo "  Quit and reopen an app if it still says a permission is missing."
}

# ---- main ------------------------------------------------------------------------------
FROM=""; WANT=()
while [ $# -gt 0 ]; do
    case "$1" in
        --from) FROM="${2:?--from needs a directory}"; FROM="${FROM/#\~/$HOME}"; shift ;;
        bansho|twigly|murmur) WANT+=("$1") ;;
        -h|--help) sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) die "unknown argument: $1 (bansho | twigly | murmur | --from DIR)" ;;
    esac
    shift
done
[ "${#WANT[@]}" -gt 0 ] || WANT=(bansho twigly murmur)

[ "$(id -u)" != 0 ] || die "run as yourself — it asks for the password itself"
if ! sudo -n true 2>/dev/null; then
    echo "apps-update needs your password once (replace apps in /Applications)."
    sudo -v || die "sudo failed"
fi
( while kill -0 $$ 2>/dev/null; do sudo -n true 2>/dev/null; sleep 50; done ) &
KEEP=$!
trap 'kill "$KEEP" 2>/dev/null || true' EXIT

for w in "${WANT[@]}"; do
    line="$(printf '%s\n' "$APPS" | grep "^$w|")"
    IFS='|' read -r name repo asset app bid panes <<<"$line"
    install_one "$name" "$repo" "$asset" "$app" "$bid" "$panes"
done
grant_panes
printf '\n'; c 32 "done: ${WANT[*]}"
