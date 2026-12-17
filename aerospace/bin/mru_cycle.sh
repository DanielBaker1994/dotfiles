#!/bin/zsh -f
# Cycle through non-empty AeroSpace workspaces in MRU order (one tap = next workspace, wraps).
# Bound to alt-backtick (Option+`) in aerospace/aerospace.toml.
# Zero extra forks before switching: reads cached MRU + non-empty list in pure Zsh builtins,
# then execs a single `aerospace workspace <target>` IPC call.
zmodload zsh/datetime

AERO=/opt/homebrew/bin/aerospace
DIR=${TMPDIR:-/tmp}
MRU=$DIR/aerospace-ws-mru
NONEMPTY=$DIR/aerospace-ws-nonempty
CYCLE=$DIR/aerospace-ws-cycle
TARGET=$DIR/aerospace-ws-cycle-target
CYCLE_TTL=4

now=$EPOCHSECONDS
stopped=""

# Fast path: continue an active walk within CYCLE_TTL seconds
if [[ -r $CYCLE ]]; then
    IFS=' ' read -r ts idx rest < "$CYCLE"
    if [[ -n ${ts-} && -n ${rest-} ]]; then
        list=(${=rest})
        count=${#list}
        if (( now - ts <= CYCLE_TTL && count >= 2 )); then
            next=$(( (idx % count) + 1 ))
            target=${list[$next]}
            print -r -- "$now $next $rest" > "$CYCLE"
            print -r -- "$target" > "$TARGET"
            exec "$AERO" workspace "$target"
        elif (( idx >= 1 && idx <= count )); then
            stopped=${list[$idx]}
        fi
    fi
fi

# Fresh walk: read cached non-empty workspaces (fallback to live query only if cache missing)
if [[ -r $NONEMPTY ]]; then
    ne=(${=$(<"$NONEMPTY")})
else
    ne=(${=$("$AERO" list-workspaces --monitor all --empty no 2>/dev/null)})
    print -r -- "${(j: :)ne}" > "$NONEMPTY"
fi
(( ${#ne} >= 1 )) || exit 0

typeset -A is_ne seen
for ws in "${ne[@]}"; do is_ne[$ws]=1; done

# Read MRU (line 1 is the current workspace); if a previous walk timed out, promote where it stopped
mru=()
if [[ -r $MRU ]]; then
    mru=(${(f)"$(<"$MRU")"})
fi
if [[ -n $stopped ]]; then
    new_mru=("$stopped")
    for ws in "${mru[@]}"; do
        [[ -n $ws && $ws != $stopped ]] && new_mru+=("$ws")
    done
    mru=("${new_mru[@]}")
    print -l -- "${mru[@]}" > "$MRU"
fi
cur=${mru[1]:-}

# Build ordered list: cur (if non-empty) -> visited non-empty (MRU) -> remaining non-empty
ordered=()
has_cur=0
if [[ -n $cur && -n ${is_ne[$cur]-} ]]; then
    ordered+=("$cur")
    seen[$cur]=1
    has_cur=1
fi
for ws in "${mru[@]}"; do
    [[ -n $ws && -n ${is_ne[$ws]-} && -z ${seen[$ws]-} ]] || continue
    ordered+=("$ws")
    seen[$ws]=1
done
for ws in "${ne[@]}"; do
    [[ -z ${seen[$ws]-} ]] || continue
    ordered+=("$ws")
    seen[$ws]=1
done

count=${#ordered}
if (( has_cur )); then
    (( count >= 2 )) || exit 0
    idx=2
else
    (( count >= 1 )) || exit 0
    idx=1
fi
target=${ordered[$idx]}

print -r -- "$now $idx ${(j: :)ordered}" > "$CYCLE"
print -r -- "$target" > "$TARGET"
exec "$AERO" workspace "$target"
