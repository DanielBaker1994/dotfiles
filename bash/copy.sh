#!/bin/bash
# copy.sh: copy text and flash a "Copied: …" toast. Usage (fzf ctrl-y): copy.sh TEXT | copy.sh - (stdin) | copy.sh --path PATH (made absolute)
t=${1:-}
[ "$t" = - ] && t=$(cat)
[ "$t" = --path ] && { t=${2#./}; case $t in /*) ;; *) t="$PWD/$t" ;; esac; }
printf %s "$t" | /usr/bin/pbcopy
exec "${BASH_SOURCE[0]%/*}/../rex/copy-path.py" toast "$t"
