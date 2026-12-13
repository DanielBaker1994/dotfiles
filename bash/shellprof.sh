#!/usr/bin/env bash
#
# shellprof — why is a new shell slow? (supports both zsh and bash)
#
#   shellprof [--zsh|--bash] [trace] [N]
#                          start one login shell with every line of its rc files
#                          (~/external/* included) timestamped; print per-file
#                          totals and the N slowest lines (default 15)
#   shellprof [--zsh|--bash] bench [N]
#                          N timed startups (default 10) next to a bare shell
#                          and /usr/bin/true
#   shellprof prompt [DIR] per-module prompt cost in DIR (starship timings)
#   shellprof zprof        zsh's built-in function-level startup profiler
#
# Defaults to zsh when $SHELL ends in /zsh, otherwise bash (override with
# --zsh / --bash or SHELLPROF_SHELL=zsh|bash).
# Traces stay in $TMPDIR/shellprof.* for a second look:
#   awk -v mode=lines -f ~/.dotfiles/bash/xtrace-summary.awk FILE | sort -t$'\t' -k1,1nr

set -euo pipefail
# shellcheck disable=SC2016 # $vars below are expanded by the child bash

here="$(cd "${BASH_SOURCE[0]%/*}" && pwd)"
summary="$here/xtrace-summary.awk"

mode="${SHELLPROF_SHELL:-}"
case "${1:-}" in
    --zsh)  mode=zsh;  shift ;;
    --bash) mode=bash; shift ;;
esac
if [[ -z "$mode" ]]; then
    [[ "${SHELL:-}" == */zsh ]] && mode=zsh || mode=bash
fi
if [[ "$mode" == zsh ]]; then
    sh="${SHELLPROF_ZSH:-$(command -v zsh)}"
else
    sh="${SHELLPROF_BASH:-$(command -v bash)}"
fi

ms_since() { echo $(((${EPOCHREALTIME/[.,]/} - ${1/[.,]/}) / 1000)); }

check_shell() {
    if [[ "$mode" == zsh ]]; then
        [[ -x "$sh" ]] || { echo "shellprof: zsh not found (set SHELLPROF_ZSH=...)" >&2; exit 1; }
        return
    fi
    local v
    v="$("$sh" -c 'echo "${BASH_VERSINFO[0]}"')"
    if ((v < 5)); then
        echo "shellprof: $sh is bash $v; tracing needs bash 5+ (brew install bash, or SHELLPROF_BASH=...)" >&2
        exit 1
    fi
}

trace() {
    local top="${1:-15}" out err t0 wall ver
    check_shell
    out="$(mktemp "${TMPDIR:-/tmp}/shellprof.XXXXXX")"
    err="$out.stderr"
    t0=$EPOCHREALTIME
    if [[ "$mode" == zsh ]]; then
        ZSHPROF="$out" "$sh" -lic exit </dev/null >/dev/null 2>"$err" || true
        ver="$("$sh" --version)"
    else
        BASHPROF="$out" "$sh" -lic exit </dev/null >/dev/null 2>"$err" || true
        ver="$("$sh" -c 'echo "bash $BASH_VERSION"')"
    fi
    wall="$(ms_since "$t0")"

    printf '\n%s (%s)\n' "$ver" "$sh"
    printf 'login shell: %s ms wall, %s ms traced (tracing itself adds some)\n' \
        "$wall" "$(awk -v mode=total -f "$summary" "$out" | cut -f1)"

    printf '\nby file\n'
    awk -v mode=files -f "$summary" "$out" | sort -t$'\t' -k1,1nr |
        awk -F'\t' '{ printf "%8.1f ms  %s\n", $1, $2 }'

    printf '\nslowest lines\n'
    { awk -v mode=lines -f "$summary" "$out" | sort -t$'\t' -k1,1nr | head -n "$top" || true; } |
        awk -F'\t' '{ loc = $3; sub(/^.*\//, "", loc)
                      printf "%8.1f ms %s %-34s %s\n", $1, ($2 > 1 ? sprintf("x%-3d", $2) : "    "), loc, $4 }'

    # bash -i without a terminal always complains about job control
    grep -vE 'cannot set terminal process group|no job control in this shell|^logout$' "$err" >"$err.tmp" || true
    mv -f "$err.tmp" "$err"
    if [ -s "$err" ]; then
        printf '\nstartup stderr (%s lines, first 5):\n' "$(wc -l <"$err" | tr -d ' ')"
        head -5 "$err" | sed 's/^/  /'
    fi
    printf '\ntrace: %s\n' "$out"
}

# N runs of CMD... -> "min / median / max ms"
timeit() {
    local n="$1" i t0 times=()
    shift
    for ((i = 0; i < n; i++)); do
        t0=$EPOCHREALTIME
        "$@" </dev/null >/dev/null 2>&1 || true
        times+=("$(ms_since "$t0")")
    done
    printf '%s\n' "${times[@]}" | sort -n |
        awk '{ a[NR] = $1 } END { printf "%5d / %5d / %5d ms", a[1], a[int((NR + 1) / 2)], a[NR] }'
}

bench() {
    local n="${1:-10}"
    check_shell
    local bare_args
    if [[ "$mode" == zsh ]]; then
        bare_args=(-f -ic exit)
    else
        bare_args=(--noprofile --norc -ic exit)
    fi
    if command -v hyperfine >/dev/null; then
        hyperfine -N --warmup 2 --runs "$n" "$sh -lic exit" "$sh ${bare_args[*]}" /usr/bin/true
        return
    fi
    printf '%d runs each (%s)      min / median / max\n' "$n" "$mode"
    printf 'process spawn  %s   (/usr/bin/true: >5 ms = slow machine, e.g. endpoint security)\n' "$(timeit "$n" /usr/bin/true)"
    printf 'bare %-4s      %s\n' "$mode" "$(timeit "$n" "$sh" "${bare_args[@]}")"
    printf 'your config    %s   (-> shellprof trace)\n' "$(timeit "$n" "$sh" -lic exit)"
}

prompt() {
    local dir="${1:-$PWD}"
    command -v starship >/dev/null || { echo "shellprof: no starship on PATH" >&2; exit 1; }
    cd "$dir"
    printf 'starship prompt in %s: %s\n\n' "$dir" "$(timeit 5 starship prompt)"
    starship timings
}

case "${1:-trace}" in
    trace) shift || true; trace "$@" ;;
    bench) shift; bench "$@" ;;
    prompt) shift; prompt "$@" ;;
    zprof) ZPROF=1 "${SHELLPROF_ZSH:-$(command -v zsh)}" -lic exit ;;
    [0-9]*) trace "$1" ;;
    -h | --help | help) sed -n '3,19p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' ;;
    *) echo "usage: shellprof [--zsh|--bash] [trace [N] | bench [N] | prompt [DIR] | zprof]" >&2; exit 2 ;;
esac
