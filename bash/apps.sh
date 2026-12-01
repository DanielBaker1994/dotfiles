# Wrappers around apps/apps-update.sh (installs/updates the apps from their one
# GitHub release; nothing is cloned or built). Sourced from .bashrc if present.
#   install_apps      bansho + twigly + murmur
#   install_bansho    install_twigly    install_murmur
#   install_zip FILE  from a zip you already downloaded (e.g. ~/Downloads/Twigly.zip)
_apps_update() { "$HOME/.dotfiles/apps/apps-update.sh" "$@"; }
install_apps()   { _apps_update "$@"; }
install_bansho() { _apps_update bansho "$@"; }
install_twigly() { _apps_update twigly "$@"; }
install_murmur() { _apps_update murmur "$@"; }
install_zip()    { _apps_update "$@"; }
