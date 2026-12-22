#!/bin/bash
# Show a file, picture or folder in the terminal: fzf previews, and pictures for cat / bat (zsh/.zshrc, bash/.bashrc).
# usage: preview.sh [--pic] PATH   (fits the fzf preview pane; --pic: pictures only, fails on anything else)
only=
[ "${1:-}" = --pic ] && only=1 && shift
f=${1:-}
case "$f" in "~"/*) f="$HOME/${f#\~/}" ;; esac
[ -z "$only" ] && [ -d "$f" ] && exec ls -la "$f"

ext=$(printf %s "${f##*.}" | tr '[:upper:]' '[:lower:]')
case "$ext" in
png | jpg | jpeg | gif | webp | avif | heic | tif | tiff | bmp | svg | ico) pic=1 ;;
*) pic= ;;
esac

# fzf never erases a kitty picture: tie it to text cells (unicode placeholders), so overwriting the text removes it
in_cells() {
    perl -0777 -e '
        my $d = <STDIN>; my $id = 1 + int(rand(0xfffffe));
        $d =~ s/\e_Ga=T,/\e_Ga=T,U=1,i=$id,/ or exit 1;
        my ($c, $r) = $d =~ /,c=(\d+),r=(\d+)/ or exit 1;
        $d =~ s/\e\[\?25[lh]|[\r\n]//g;
        my @row = map { ref $_ ? ($_->[0] .. $_->[1]) : $_ } 0x305, 0x30D, 0x30E, 0x310, 0x312, [0x33D, 0x33F], 0x346,
            [0x34A, 0x34C], [0x350, 0x352], 0x357, 0x35B, [0x363, 0x36F], [0x483, 0x487], [0x592, 0x595],
            [0x597, 0x599], [0x59C, 0x5A1], 0x5A8, 0x5A9, 0x5AB, 0x5AC, 0x5AF, 0x5C4, [0x610, 0x617],
            [0x657, 0x65B], 0x65D, 0x65E, [0x6D6, 0x6DC], [0x6DF, 0x6E2], 0x6E4, 0x6E7, 0x6E8, 0x6EB, 0x6EC;
        print $d; binmode STDOUT, ":utf8";
        for my $y (0 .. ($r > @row ? $#row : $r - 1)) {
            printf "\e[38;2;%d;%d;%dm", $id >> 16, ($id >> 8) & 255, $id & 255;
            print chr(0x10EEEE), chr($row[$y]), chr($row[0]), chr(0x10EEEE) x ($c - 1), "\e[39m\n";
        }'
}

if [ -n "$pic" ] && [ -r "$f" ] && command -v chafa >/dev/null; then
    # Rex and Ghostty draw real pixels (kitty graphics), but chafa does not know the name xterm-rex
    fmt=()
    case "${TERM_PROGRAM:-}:${TERM:-}" in
    rex:* | ghostty:* | *:xterm-rex | *:xterm-ghostty | *:xterm-kitty) fmt=(-f kitty) ;;
    esac
    if [ -n "${FZF_PREVIEW_COLUMNS:-}" ]; then
        size="${FZF_PREVIEW_COLUMNS}x${FZF_PREVIEW_LINES}"
    else
        read -r rows cols < <(stty size 2>/dev/null </dev/tty)
        size="${cols:-80}x$((${rows:-40} * 3 / 4))"
    fi
    draw() { chafa ${fmt[@]+"${fmt[@]}"} --probe=off --animate=off --size="$size" "$1" 2>/dev/null; }
    show() {
        if [ -n "${FZF_PREVIEW_COLUMNS:-}" ] && [ ${#fmt[@]} -gt 0 ]; then
            draw "$1" | in_cells
            return "${PIPESTATUS[0]}"
        fi
        draw "$1"
    }
    show "$f" && exit
    # a format chafa cannot read (HEIC, ICO…): go through ImageMagick
    tmp=$(mktemp -t preview) && trap 'rm -f "$tmp"' EXIT
    magick "${f}[0]" "png:$tmp" 2>/dev/null && show "$tmp" && exit
fi
[ -n "$only" ] && exit 1
bat --color=always --style=plain --paging=never --line-range=:120 -- "$f" 2>/dev/null || head -n 120 -- "$f"
