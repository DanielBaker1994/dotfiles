#!/usr/bin/env bash
# Dedicated workflow commands.
# Sourced from ~/.bashrc — drop reusable day-to-day shell helpers here.

# ff <name> — print a shell function's definition, then a `vim +N file`
# command that jumps straight to where it is defined.
ff() {
    local fn="${1-}"
    if [[ -z "$fn" ]]; then
        echo "usage: ff <function-name>" >&2
        return 1
    fi
    if ! declare -f "$fn" >/dev/null 2>&1; then
        echo "ff: '$fn' is not a shell function" >&2
        return 1
    fi

    # declare -F only reports the definition file/line when extdebug is on.
    local _ line file had_extdebug=0
    shopt -q extdebug && had_extdebug=1
    shopt -s extdebug
    read -r _ line file < <(declare -F "$fn")
    ((had_extdebug)) || shopt -u extdebug

    # bat for highlighted output when available (aliases don't expand inside
    # functions, and --no-pager keeps it inline); plain declare -f otherwise.
    if command -v bat >/dev/null 2>&1; then
        declare -f "$fn" | bat --no-pager --language bash --style=plain
    else
        declare -f "$fn"
    fi
    echo
    if [[ -n "${file:-}" && -n "${line:-}" ]]; then
        echo "vim +$line $file"
    else
        echo "# definition location not found (interactive/eval'd function?)"
    fi
}

# funcsearch — fzf over your own shell functions (~/.bashrc, ~/.dotfiles, ~/external, ~/src/home_server); the right side shows what ff prints (definition + vim +N file).
#   funcsearch        enter: print it (ff)   ctrl-o: open in nvim at the definition
funcsearch() {
    fs
}
fs() {
    local dir fn _ line file sel key had=0
    dir=$(mktemp -d) || return
    shopt -q extdebug && had=1
    shopt -s extdebug # declare -F reports file/line only with extdebug
    while read -r _ _ fn; do
        [[ $fn == _* || $fn == */* ]] && continue
        read -r _ line file < <(declare -F "$fn")
        # only our files (off for now: fs lists every function)
        # le in # only ours: skip library functions (fzf, zoxide, ...)
        #     "$HOME"/.bashrc | "$HOME"/.bash_profile | "$HOME"/.dotfiles/* | "$HOME"/external/* | "$HOME"/home_server/*) ;;
        #     *) continue ;;
        # esac
        {
            declare -f "$fn"
            echo
            echo "vim +$line $file"
        } >"$dir/$fn"
    done < <(declare -F)
    ((had)) || shopt -u extdebug
    sel=$(cd "$dir" && command ls | fzf --expect=ctrl-o --prompt='function> ' \
        --border-label=' ⏎ print · ^o nvim ' --border-label-pos=3:bottom --preview-window='right:65%,<50(down,50%)' \
        --preview 'bat --color=always --language bash --style=plain --paging=never ./{} 2>/dev/null || cat ./{}')
    rm -rf "$dir"
    key=$(sed -n 1p <<<"$sel")
    fn=$(sed -n 2p <<<"$sel")
    [[ -n $fn ]] || return 0
    if [[ $key == ctrl-o ]]; then
        read -r _ line file < <(
            shopt -s extdebug
            declare -F "$fn"
        )
        nvim "+$line" "$file"
    else
        ff "$fn"
    fi
}
