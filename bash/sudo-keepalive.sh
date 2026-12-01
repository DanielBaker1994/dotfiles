# sudo_keepalive: ask for the sudo password ONCE, then keep the sudo timestamp
# fresh in the background until the calling script exits. sudo's default 5-minute
# window otherwise lapses during long steps (brew casks, cargo builds, downloads)
# and the next sudo asks again. No password is stored anywhere: the loop only
# refreshes sudo's own timestamp (`sudo -n -v`).
# A script run from another one that already did this (workspace_setup.sh ->
# apps-update.sh) sees SUDO_KEEPALIVE_PID and reuses the parent's loop.
sudo_keepalive() {
    sudo -v || return 1
    [ -n "${SUDO_KEEPALIVE_PID:-}" ] && return 0
    local owner=$$
    ( while kill -0 "$owner" 2>/dev/null; do sudo -n -v 2>/dev/null || exit; sleep 30; done ) &
    SUDO_KEEPALIVE_PID=$!
    export SUDO_KEEPALIVE_PID
    trap 'kill "$SUDO_KEEPALIVE_PID" 2>/dev/null' EXIT
}
