#!/usr/bin/env bash
# popup-bg.sh: the frosted glass behind the prefix+w / a / n lists: today's Japan photo blurred, a lit panel, a search pill (kitty graphics below the text).
# usage: popup-bg.sh [PROMPT_ROW]   fzf runs it in the popup pane (init.lua MENU_SH, pick.sh); 0 = no search pill. Photo: ghostty/images/current.jpg
set -u
PROW=${1:-3}       # text row of the prompt (popup.fzfrc: margin, title, blank, prompt)
CW=14 CH=28        # pixels per cell of the baked image; kitty scales it to the real cells

src="$(cd "${BASH_SOURCE[0]%/*}/.." && pwd)/ghostty/images/current.jpg"
[ -e "$src" ] || exit 0
name=$(readlink "$src" || echo current); name=${name##*/}; name=${name%.jpg}
dir="$HOME/Library/Caches/dotfiles/popup-bg"
base="$dir/$name-blur.png"   # the blurred photo, once per photo

size() { read -r rows cols < <(stty size </dev/tty) 2>/dev/null && [ "${rows:-0}" -gt 0 ] && [ "${cols:-0}" -gt 0 ]; }
show() { # the whole pane
    printf '\0337\033[H\033_Ga=T,f=100,t=f,i=7332,p=1,z=-1073741825,c=%d,r=%d,C=1,q=2;%s\033\\\0338' \
        "$cols" "$rows" "$(printf %s "$1" | base64 | tr -d '\n')" >/dev/tty
}

# bake OUT: one magick run for a pane of $cols x $rows cells
bake() {
    local W=$((cols * CW)) H=$((rows * CH)) x0 y0 x1 y1 card pill=()
    x0=$((CW * 12 / 10)) y0=$((CH * 35 / 100)) x1=$((W - x0)) y1=$((H - y0))
    card="roundrectangle $x0,$y0 $x1,$y1 26,26"
    if ((PROW > 0)); then
        pill=(-fill 'rgba(255,255,255,0.09)' -stroke 'rgba(255,255,255,0.28)' -strokewidth 1.5
            -draw "roundrectangle $((CW * 34 / 10)),$((PROW * CH - 5)) $((W - CW * 34 / 10)),$((PROW * CH + CH + 5)) 20,20")
    fi
    mkdir -p "$dir" && [ -f "$base" ] || magick "$src" -resize '640x400^' -gravity center -extent 640x400 -blur 0x8 -modulate 95,140 \
        -depth 8 -strip "png:$base.$$" && { [ -f "$base" ] || mv "$base.$$" "$base"; } || return 1
    # outside the panel (dimmed), its shadow, the panel, a top sheen, a rim brighter at the top, the search pill
    magick \( "$base" -resize "${W}x$H^" -gravity center -extent "${W}x$H" -write mpr:blur +delete \) \
        \( -size "${W}x$H" xc:black -fill white -draw "$card" -write mpr:mask +delete \) \
        \( mpr:blur -fill '#101118' -colorize 50 \) \
        \( -size "${W}x$H" xc:none -fill '#000000aa' -draw "roundrectangle $x0,$((y0 + 9)) $x1,$((y1 + 8)) 26,26" -blur 0x10 \) -composite \
        \( mpr:blur -fill '#14151f' -colorize 62 \) mpr:mask -composite \
        \( -size "${W}x$((H * 42 / 100))" gradient:'rgba(255,255,255,0.13)-rgba(255,255,255,0)' -background none -gravity north -extent "${W}x$H" \
            \( mpr:mask -alpha copy \) -compose DstIn -composite \) -compose Over -composite \
        \( -size "${W}x$H" gradient:'rgba(255,255,255,0.75)-rgba(255,255,255,0.14)' \
            \( -size "${W}x$H" xc:none -fill none -stroke white -strokewidth 1.5 -draw "$card" -alpha extract \) \
            -compose CopyOpacity -composite -channel A -evaluate multiply 0.65 +channel \) -compose Over -composite \
        ${pill[@]+"${pill[@]}"} -depth 8 -strip "png:$1.$$" && mv "$1.$$" "$1"
}

size || exit 0
png="$dir/$name-${cols}x$rows-$PROW.png"
[ -f "$png" ] && { show "$png"; exit 0; }
printf '\033_Ga=d,d=i,i=7332,q=2\033\\' >/dev/tty   # a panel of another size would sit wrong
# first popup of this photo and size: bake behind the list (under a second), never making it wait
(
    find "$dir" -type f -mtime +2 -delete 2>/dev/null
    want="$cols $rows"
    bake "$png" && size && [ "$cols $rows" = "$want" ] && show "$png"
) </dev/null >/dev/null 2>&1 &
