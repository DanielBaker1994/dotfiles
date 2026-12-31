# cat / bat draw pictures in the terminal; anything else (text, pipes, options, svg source) is the normal command.
# usage: cat photo.png    bat a.jpg b.heic    (sourced by zsh/.zshrc and bash/.bashrc)
_pic_or() {
    local cmd="$1" a pics=1
    shift
    [ -t 1 ] && [ $# -gt 0 ] || pics=
    for a in "$@"; do
        case "$a" in
        *.[pP][nN][gG] | *.[jJ][pP][gG] | *.[jJ][pP][eE][gG] | *.[gG][iI][fF] | *.[wW][eE][bB][pP] | *.[aA][vV][iI][fF] | *.[hH][eE][iI][cC] | *.[tT][iI][fF] | *.[tT][iI][fF][fF] | *.[bB][mM][pP] | *.[iI][cC][oO]) [ -r "$a" ] || pics= ;;
        *) pics= ;;
        esac
    done
    if [ -z "$pics" ]; then
        if [ "$cmd" = bat ]; then command bat --no-pager "$@"; else command "$cmd" "$@"; fi
        return
    fi
    for a in "$@"; do "$HOME/.dotfiles/bash/preview.sh" "$a"; done
}
unalias cat bat 2>/dev/null
function cat { _pic_or cat "$@"; }
function bat { _pic_or bat "$@"; }

# pics = large thumbnails with names, real images in Rex / Ghostty.    usage: pics [folder | files...]
function pics {
    local fmt=symbols
    case "${TERM_PROGRAM:-}:${TERM:-}" in rex:* | ghostty:* | *:xterm-rex | *:xterm-ghostty | *:xterm-kitty) fmt=kitty ;; esac
    if [ $# -eq 0 ] || { [ $# -eq 1 ] && [ -d "$1" ]; }; then
        find "${1:-.}" -maxdepth 1 -type f \( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' -o -iname '*.gif' -o -iname '*.webp' \) -print0 |
            sort -z | xargs -0 sh -c '[ $# -gt 0 ] && exec chafa -f "$0" --probe=off --animate=off --grid 2 --label on "$@"' "$fmt"
    else
        chafa -f "$fmt" --probe=off --animate=off --grid 2 --label on "$@"
    fi
}
