#!/usr/bin/env bash
# apps-update — install or update bansho, twigly and murmur (dbVoiceAnywhere) from the one
# GitHub release each repo publishes with `make release`. Nothing is cloned or built here.
#
#   apps-update                          all three, latest release from GitHub
#   apps-update twigly                   just one (bansho | twigly | murmur)
#   apps-update ~/Downloads/Twigly.zip   from a zip you already have (browser download when
#                                        GitHub fails here; each repo's `make install` too)
#
# Per app: unzip → xattr -cr → stop it → sudo rm -rf the old .app → sudo mv the new one in
# → launch. All three are signed with one stable cert, so privacy grants survive updates;
# only when the signature differs from the copy it replaces (first install) are the app's
# old, stale grants reset and the System Settings panes opened to turn it on once.
set -euo pipefail
export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

# name | owner/repo | zip | app | bundle id | privacy panes
APPS="
bansho|DanielBaker1994/dotfileApp|bansho.zip|bansho|dev.danielbaker.bansho|AllFiles ScreenCapture Accessibility
twigly|DanielBaker1994/twigly|Twigly.zip|Twigly|dev.twigly.app|
murmur|DanielBaker1994/murmur-youtube|dbVoiceAnywhere.zip|dbVoiceAnywhere|ai.pivotstudio.dbvoiceanywhere|Accessibility Microphone
"
GUI="gui/$(id -u)"
AGENTS="$HOME/Library/LaunchAgents"
PANES=() FAILED=()

ok()  { printf '\033[32m  ✔ %s\033[0m\n' "$*"; }
die() { printf '\033[31mapps-update: %s\033[0m\n' "$*" >&2; exit 1; }
req() { codesign -d -r- "$1" 2>&1 | sed -n 's/^designated => //p' || true; }

stop_app() {   # bansho's login agent has KeepAlive: boot it out first or launchd respawns it
    local pat="/$1.app/Contents/MacOS/" p
    if [ "$1" = bansho ]; then
        for p in "$AGENTS"/dev.danielbaker.{bansho,kitchen-sink,workspace-switcher}.*.plist; do
            [ -f "$p" ] && launchctl bootout "$GUI" "$p" 2>/dev/null || true
        done
    fi
    pkill -f "$pat" || true
    for _ in $(seq 30); do pgrep -f "$pat" >/dev/null || return 0; sleep 0.1; done
    pkill -9 -f "$pat" || true; sleep 0.3
}

install_one() {
    local name=$1 repo=$2 asset=$3 app=$4 bid=$5 panes=$6 zip=$7
    local dst="/Applications/$app.app" tmp old new p
    printf '\n\033[1;36m== %s ==\033[0m\n' "$name"
    tmp="$(mktemp -d)"
    if [ -z "$zip" ]; then
        zip="$tmp/$asset"
        curl -fsSL --retry 3 --retry-all-errors -o "$zip" \
            "https://github.com/$repo/releases/latest/download/$asset" || {
            printf '\033[31m  ✘ could not download %s\033[0m\n' "$asset"
            FAILED+=("https://github.com/$repo/releases/latest/download/$asset"); rm -rf "$tmp"; return 0; }
    fi
    ditto -x -k "$zip" "$tmp"
    [ -d "$tmp/$app.app" ] || die "$zip has no $app.app"
    xattr -cr "$tmp/$app.app"   # quarantine: the builds are not notarized
    new="$(req "$tmp/$app.app")"; old="$([ -e "$dst" ] && req "$dst" || true)"

    stop_app "$app"
    sudo rm -rf "$dst"
    sudo mv "$tmp/$app.app" "$dst"
    rm -rf "$tmp"
    ok "installed $app $(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$dst/Contents/Info.plist" 2>/dev/null)"

    case "$name" in
    bansho)
        for p in kitchen-sink workspace-switcher; do   # the app's earlier names
            rm -f "$AGENTS/dev.danielbaker.$p".*.plist; sudo rm -rf "/Applications/$p.app"
        done
        mkdir -p "$AGENTS"   # login item: the quick agent (Hyper+S / Hyper+X)
        sed "s|__APP__|$dst|g" "$dst/Contents/Resources/config/launchd/$bid.quick.plist" > "$AGENTS/$bid.quick.plist"
        launchctl bootstrap "$GUI" "$AGENTS/$bid.quick.plist" 2>/dev/null || launchctl load "$AGENTS/$bid.quick.plist"
        open -n -g "$dst" ;;   # -n: else LaunchServices just re-activates the quick agent
    twigly)
        mkdir -p "$HOME/.local/bin"
        ln -sfn "$dst/Contents/Resources/twigly-wt.sh" "$HOME/.local/bin/twigly"
        open -g "$dst" ;;
    *)  open -g "$dst" ;;
    esac
    ok "running"

    if [ "$new" != "$old" ]; then   # grants are keyed to the signature; stale ones fail silently
        tccutil reset All "$bid" >/dev/null 2>&1 || true
        for p in $panes; do PANES+=("$app|$p"); done
    fi
}

WANT=()
for a in "$@"; do
    case "$a" in
    -h|--help) sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    bansho|twigly|murmur) WANT+=("$a|") ;;
    *.zip)
        [ -f "$a" ] || die "no such file: $a"
        case "$(basename "$a")" in   # browsers may add " (1)"
            bansho*) WANT+=("bansho|$a") ;; Twigly*) WANT+=("twigly|$a") ;;
            dbVoiceAnywhere*) WANT+=("murmur|$a") ;;
            *) die "$a is not bansho.zip, Twigly.zip or dbVoiceAnywhere.zip" ;;
        esac ;;
    *) die "unknown argument: $a (try --help)" ;;
    esac
done
[ "${#WANT[@]}" -gt 0 ] || WANT=("bansho|" "twigly|" "murmur|")

[ "$(id -u)" != 0 ] || die "run as yourself — it asks for the password itself"
. "$HOME/.dotfiles/bash/sudo-keepalive.sh"
sudo_keepalive || die "sudo failed"

for w in "${WANT[@]}"; do
    IFS='|' read -r name repo asset app bid panes <<<"$(grep "^${w%%|*}|" <<<"$APPS")"
    install_one "$name" "$repo" "$asset" "$app" "$bid" "$panes" "${w#*|}"
done

if [ "${#PANES[@]}" -gt 0 ]; then
    printf '\n\033[1;36m== permissions (once — they survive updates) ==\033[0m\n'
    for e in "${PANES[@]}"; do
        echo "  Turn ON ${e%%|*} in the Privacy & Security pane that just opened (${e#*|})."
        echo "    Not listed? Drag it in from the Finder window."
        open "x-apple.systempreferences:com.apple.preference.security?Privacy_${e#*|}"
        open -R "/Applications/${e%%|*}.app"
        if [ -t 0 ]; then read -r -p "    Enter when done… " _ || true; fi
    done
fi
if [ "${#FAILED[@]}" -gt 0 ]; then
    printf '\n\033[31mNot installed. Open each link in your browser, then run apps-update ~/Downloads/<file>.zip:\033[0m\n'
    printf '  %s\n' "${FAILED[@]}"
    exit 1
fi
