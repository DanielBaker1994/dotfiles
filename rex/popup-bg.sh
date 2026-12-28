#!/usr/bin/env bash
# popup-bg.sh: the frosted glass behind the prefix+w / a / n lists: today's Japan photo blurred, filling the popup, a search pill (kitty graphics below the text).
# usage: popup-bg.sh [PROMPT_ROW]   fzf runs it in the popup pane (init.lua MENU_SH, pick.sh); 0 = no search pill
#        popup-bg.sh --bake         make today's two images now (ghostty/rotate-bg.sh does). Photo: ghostty/images/current.jpg
set -u

src="$(cd "${BASH_SOURCE[0]%/*}/.." && pwd)/ghostty/images/current.jpg"
[ -e "$src" ] || exit 0
name=$(readlink "$src" || echo current); name=${name##*/}; name=${name%.jpg}
dir="$HOME/Library/Caches/dotfiles/popup-bg"
glass="$dir/$name-fill.png"   # one per photo, stretched by kitty to any popup size
tone="$dir/$name-fill.tone" # the glass's average colour, for Rex's padding, which can't show an image
pill="$dir/pill.png"           # 10 x 3 cells of 14 x 28 px: left cap, stretchable middle, right cap

# bake: about half a second, once per photo; ignores the popup closing under it
bake() {
    trap '' HUP TERM
    mkdir -p "$dir" || return 1
    find "$dir" -type f -mtime +2 -delete 2>/dev/null
    [ -f "$pill" ] || { magick -size 140x84 xc:none -fill 'rgba(255,255,255,0.09)' -stroke 'rgba(255,255,255,0.28)' -strokewidth 1.5 \
        -draw 'roundrectangle 6,23 133,61 20,20' -depth 8 -strip "png32:$pill.$$" && mv "$pill.$$" "$pill"; } || return 1
    # the blurred photo tinted with a top sheen, right to every edge
    magick \( "$src" -resize '280x140^' -gravity center -extent 280x140 -blur 0x3.5 -modulate 95,140 -resize '1120x560!' -fill '#14151f' -colorize 62 \) \
        \( -size 1120x240 gradient:'rgba(255,255,255,0.10)-rgba(255,255,255,0)' -background none -gravity north -extent 1120x560 \) -compose Over -composite \
        -depth 8 -strip "png:$glass.$$" && mv "$glass.$$" "$glass" || return 1
    local c; c=$(magick "$glass" -scale '1x1!' -format '#%[hex:p{0,0}]' info:) && printf '%s\n' "${c:0:7}" >"$tone"
}

# show: glass over the whole pane, the pill in three pieces round the prompt (one write, so fzf can't cut into it)
show() {
    local rows cols out
    read -r rows cols < <(stty size </dev/tty) 2>/dev/null || return 0
    [ "${rows:-0}" -gt 0 ] && [ "${cols:-0}" -gt 12 ] || return 0
    b64() { printf %s "$1" | base64 | tr -d '\n'; }
    piece() { printf '\033[%d;%dH\033_Ga=p,i=7333,p=%d,z=-1073741825,x=%d,y=0,w=%d,h=84,c=%d,r=3,C=1,q=2\033\\' "$PROW" "$1" "$2" "$3" "$4" "$5"; }
    out=$(
        printf '\0337\033]11;%s\033\\' "$(<"$tone")"   # the pane's own colour, padding included
        printf '\033[H\033_Ga=T,f=100,t=f,i=7332,p=1,z=-1073741826,c=%d,r=%d,C=1,q=2;%s\033\\' "$cols" "$rows" "$(b64 "$glass")"
        printf '\033_Ga=d,d=I,i=7333,q=2\033\\'
        if ((PROW > 0)); then
            printf '\033_Ga=t,f=100,t=f,i=7333,q=2;%s\033\\' "$(b64 "$pill")"
            piece 4 1 0 42 3
            piece 7 2 42 56 $((cols - 12))
            piece $((cols - 5)) 3 98 42 3
        fi
        printf '\0338'
    )
    printf %s "$out" >/dev/tty
}

[ "${1:-}" = --bake ] && { [ -f "$glass" ] && [ -f "$tone" ] && [ -f "$pill" ] || bake; exit; }
PROW=${1:-3}       # text row of the prompt (popup.fzfrc: margin, title, blank, prompt)
[ -f "$glass" ] && [ -f "$tone" ] && [ -f "$pill" ] && { show; exit 0; }
# a photo not baked yet: do it behind the list, never making it wait
( bake && show ) </dev/null >/dev/null 2>&1 &
