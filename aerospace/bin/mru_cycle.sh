#!/bin/sh
# Cycle through non-empty AeroSpace workspaces in MRU order (one tap = next workspace, wraps).
# Bound to alt-backtick (Option+`) in aerospace/aerospace.toml.
# Rapid taps within CYCLE_TTL seconds walk a fixed snapshot so you visit #2 -> #3 -> #4 -> ...
# without ping-ponging; pausing > CYCLE_TTL or switching manually resets the walk.
set -u

AERO=/opt/homebrew/bin/aerospace
DIR="${TMPDIR:-/tmp}"
MRU="$DIR/aerospace-ws-mru"
CYCLE="$DIR/aerospace-ws-cycle"
TARGET="$DIR/aerospace-ws-cycle-target"
CYCLE_TTL=2

now=$(/bin/date +%s)

# Fast path: continue an active walk within CYCLE_TTL seconds (1 aerospace IPC call, no list query)
if [ -r "$CYCLE" ]; then
    IFS=' ' read -r ts idx list < "$CYCLE" || ts=""
    if [ -n "${ts:-}" ] && [ $((now - ts)) -le "$CYCLE_TTL" ] && [ -n "${list:-}" ]; then
        set -- $list
        count=$#
        if [ "$count" -ge 2 ]; then
            next=$(( (idx + 1) % count ))
            i=0; target=""
            for ws in "$@"; do
                if [ "$i" = "$next" ]; then target="$ws"; break; fi
                i=$((i + 1))
            done
            if [ -n "$target" ]; then
                printf '%s %s %s\n' "$now" "$next" "$list" > "$CYCLE"
                printf '%s\n' "$target" > "$TARGET"
                exec "$AERO" workspace "$target"
            fi
        fi
    fi
fi

# Fresh walk: snapshot non-empty workspaces in MRU order
cur=$("$AERO" list-workspaces --focused 2>/dev/null) || exit 0
nonempty=" $("$AERO" list-workspaces --monitor all --empty no 2>/dev/null | tr '\n' ' ') "

# Promote current workspace to top of MRU so where we stopped previously is #1
if [ -n "$cur" ]; then
    out="$cur"
    if [ -r "$MRU" ]; then
        while IFS= read -r line; do
            [ -n "$line" ] && [ "$line" != "$cur" ] && out="$out
$line"
        done < "$MRU"
    fi
    printf '%s\n' "$out" > "$MRU"
fi

# Build ordered list: cur (if non-empty) -> visited non-empty (MRU) -> other non-empty
ordered=""
has_cur=0
case "$nonempty" in *" $cur "*) ordered="$cur"; has_cur=1 ;; esac

if [ -r "$MRU" ]; then
    while IFS= read -r ws; do
        [ -n "$ws" ] || continue
        case "$nonempty" in *" $ws "*) ;; *) continue ;; esac
        case " $ordered " in *" $ws "*) continue ;; esac
        ordered="${ordered:+$ordered }$ws"
    done < "$MRU"
fi

for ws in $nonempty; do
    case " $ordered " in *" $ws "*) continue ;; esac
    ordered="${ordered:+$ordered }$ws"
done

set -- $ordered
count=$#
if [ "$has_cur" = 1 ]; then
    [ "$count" -ge 2 ] || exit 0
    idx=1
    target="$2"
else
    [ "$count" -ge 1 ] || exit 0
    idx=0
    target="$1"
fi

printf '%s %s %s\n' "$now" "$idx" "$ordered" > "$CYCLE"
printf '%s\n' "$target" > "$TARGET"
exec "$AERO" workspace "$target"
