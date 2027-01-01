#!/usr/bin/env bash
# delta.sh: lazygit's side-by-side diff, except that new and deleted files (one side would be empty) are unified.
# usage: git diff | [WIDTH=cols] delta.sh      (lazygit/config.yml diffRenderers; | in lazygit = unified for everything)
one="delta --features=glass --paging=never ${WIDTH:+--width=$WIDTH}"
exec awk -v one="$one" -v two="$one --side-by-side" '
    function to(cmd) { if (cmd != out) { if (out) close(out); out = cmd } }
    function flush_held() { if (held != "") { printf "%s", held | out; held = "" } }
    { plain = $0; gsub(/\033\[[0-9;]*m/, "", plain) }
    plain ~ /^diff --/ { held = held $0 "\n"; waiting = 1; next }              # the line after it tells new / deleted / changed
    waiting { waiting = 0; to(plain ~ /^(new|deleted) file mode/ ? one : two); flush_held() }
    !out { held = held $0 "\n"; next }                                         # commit message: goes with the first file
    { print | out }
    END { if (!NR) system(one " </dev/null")                                   # lazygit asks with an empty diff first whether rows can be staged
          if (held != "") { if (!out) out = one; flush_held() } if (out) close(out) }'
