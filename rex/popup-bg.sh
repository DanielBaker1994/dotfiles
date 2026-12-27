#!/usr/bin/env bash
# popup-bg.sh: today's Japan photo, faint, behind the prefix+w / a / n lists (kitty graphics below the text, like nvim's bgimage.lua).
# usage: fzf runs it inside the popup pane (init.lua MENU_SH, pick.sh newprompt); the photo is ghostty/images/current.jpg, rotated daily by rotate-bg.sh
set -u
OPACITY=5          # percent, same as nvim and ghostty
BG='#1a1b26'       # TokyoNight Night, the pane's own background
W=1280 H=800       # one copy per photo; each popup crops it, so nothing is resized again

src="$(cd "${BASH_SOURCE[0]%/*}/.." && pwd)/ghostty/images/current.jpg"
[ -e "$src" ] || exit 0
name=$(readlink "$src" || echo current); name=${name##*/}
png="$HOME/Library/Caches/dotfiles/popup-bg/${name%.jpg}-$OPACITY.png"

# the whole pane, showing the middle of the copy in the pane's shape (a cell is about 10 x 21)
place() {
    local rows cols w=$W h=$H
    read -r rows cols < <(stty size </dev/tty) || return 0
    [ "${rows:-0}" -gt 0 ] && [ "${cols:-0}" -gt 0 ] || return 0
    if ((cols * 10 * H > rows * 21 * W)); then h=$((W * rows * 21 / (cols * 10))); else w=$((H * cols * 10 / (rows * 21))); fi
    printf '\0337\033[H\033_Ga=T,f=100,t=f,i=7332,p=1,z=-1073741825,x=%d,y=%d,w=%d,h=%d,c=%d,r=%d,C=1,q=2;%s\033\\\0338' \
        $(((W - w) / 2)) $(((H - h) / 2)) "$w" "$h" "$cols" "$rows" "$(printf %s "$png" | base64)" >/dev/tty
}

[ -f "$png" ] && { place; exit 0; }
# first popup with a new photo: bake behind the list (about half a second), never making it wait
(
    mkdir -p "${png%/*}" &&
        magick "$src" -resize "${W}x$H^" -gravity center -extent "${W}x$H" -fill "$BG" -colorize $((100 - OPACITY)) \
            -depth 8 -strip "png:$png.$$" &&
        mv "$png.$$" "$png" && place
) </dev/null >/dev/null 2>&1 &
