# Dedicated Zsh workflow helpers (sourced from ~/.zshrc).
# Zsh counterpart to bash/workflow.sh — uses zsh/parameter ($functions_source)
# instead of Bash's `shopt -s extdebug; declare -F`.

zmodload zsh/parameter

# _wf_fn_loc NAME: prints "<line> <file>" for a Zsh function (empty if unknown)
_wf_fn_loc() {
    local fn="$1" file line
    file="${functions_source[$fn]:-}"
    [[ -n "$file" && -r "$file" ]] || return 1
    # Zsh tracks the source file via $functions_source; locate the definition line in it.
    line=$(grep -nE "^[[:space:]]*(function[[:space:]]+)?${fn}[[:space:]]*(\(\))?[[:space:]]*\{" "$file" | head -n1 | cut -d: -f1)
    printf '%s %s\n' "${line:-1}" "$file"
}

# ff <name> — print a shell function's definition, then `vim +N file`
ff() {
    local fn="${1-}"
    if [[ -z "$fn" ]]; then
        echo "usage: ff <function-name>" >&2
        return 1
    fi
    if ! (( $+functions[$fn] )); then
        echo "ff: '$fn' is not a shell function" >&2
        return 1
    fi

    local line="" file=""
    read -r line file < <(_wf_fn_loc "$fn" 2>/dev/null || true)

    if (( $+commands[bat] )); then
        whence -f -- "$fn" | bat --no-pager --language bash --style=plain
    else
        whence -f -- "$fn"
    fi
    echo
    if [[ -n "$file" && -n "$line" ]]; then
        echo "vim +$line $file"
    else
        echo "# definition location not found (interactive/eval'd function?)"
    fi
}

# funcsearch / fs — fzf over your own shell functions (~/.zshrc, ~/.dotfiles, ~/external, ~/src/home_server)
#   funcsearch        enter: print it (ff)   ctrl-o: open in nvim at the definition
funcsearch() { fs; }
fs() {
    local dir fn line file sel key
    dir=$(mktemp -d) || return
    for fn in "${(@ok)functions}"; do
        [[ $fn == _* || $fn == */* ]] && continue
        file="${functions_source[$fn]:-}"
        # only our files (off for now: fs lists every function)
        # case $file in
        #     "$HOME"/.zshrc | "$HOME"/.zprofile | "$HOME"/.dotfiles/* | "$HOME"/external/* | "$HOME"/src/home_server/*) ;;
        #     *) continue ;;
        # esac
        read -r line _ < <(_wf_fn_loc "$fn" 2>/dev/null || echo "1")
        {
            whence -f -- "$fn"
            echo
            echo "vim +$line $file"
        } >"$dir/$fn"
    done
    sel=$(cd "$dir" && command ls | fzf --expect=ctrl-o --prompt='function> ' \
        --border-label=' ⏎ to prompt · ^o nvim ' --border-label-pos=3:bottom --preview-window='right:65%,<50(down,50%)' \
        --preview 'bat --color=always --language bash --style=plain --paging=never ./{} 2>/dev/null || cat ./{}')
    rm -rf "$dir"
    key=$(sed -n 1p <<<"$sel")
    fn=$(sed -n 2p <<<"$sel")
    [[ -n $fn ]] || return 0
    if [[ $key == ctrl-o ]]; then
        read -r line file < <(_wf_fn_loc "$fn" 2>/dev/null || true)
        [[ -n "$file" ]] && nvim "+${line:-1}" "$file"
    else
        print -z -- "$fn "   # types the name on the prompt, nothing runs
    fi
}
