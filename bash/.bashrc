#!/usr/bin/env bash

# machine-local overrides (not in this repo), first so they can seed PATH/exports
if [ -f "$HOME/external/.bashrc" ]; then
    source "$HOME/external/.bashrc"
fi

# List every AeroSpace window: id | app | workspace | layout | title
aerospacelist() {
    aerospace list-windows --all --format "%{window-id} | %{app-name} | %{workspace} | %{window-parent-container-layout} | %{window-title}"
}

# restart AeroSpace to re-tile everything
refresh_aerospace() {
    pkill -x AeroSpace
    while pgrep -x AeroSpace >/dev/null; do sleep 0.1; done
    open -a AeroSpace && echo "AeroSpace restarted"
}

# close Rex sessions by label (default $CLOSE_SPACES, override in ~/external/.bashrc); skips the one you're in
#   close_spaces bansho quickterm
export CLOSE_SPACES="${CLOSE_SPACES:-bansho quickterm}"
close_spaces() {
    local -a names=("$@")
    # shellcheck disable=SC2206  # intentional word splitting of the env var
    ((${#names[@]})) || names=($CLOSE_SPACES)
    local json name id here
    json=$(rex ls --json) || return 1
    here=$(rex whoami --json 2>/dev/null | jq -r '.session_id // empty')
    for name in "${names[@]}"; do
        id=$(jq -r --arg n "$name" '.sessions[] | select(.label==$n) | .session_id' <<<"$json" | head -n1)
        if [ -z "$id" ]; then echo "close_spaces: no session named '$name'" >&2; continue; fi
        if [ "$id" = "$here" ]; then echo "close_spaces: skipping '$name' (you're in it)" >&2; continue; fi
        rex kill "$id" >/dev/null && echo "closed $name"
    done
}

# ssh in a Rex pane: the pane is labelled with the host while connected (prefix+. renames by hand)
#   ssh media-stack
ssh() {
    [ -n "${REX_BLOCK:-}" ] || { command ssh "$@"; return; }
    local host old rc
    host=$(command ssh -G "$@" 2>/dev/null | awk '/^host /{print $2; exit}')
    old=$(rex block inspect "$REX_BLOCK" --json 2>/dev/null | jq -r '.block.label // ""')
    [ -n "$host" ] && rex block rename "$REX_BLOCK" "$host" >/dev/null 2>&1
    command ssh "$@"; rc=$?
    [ -n "$host" ] && rex block rename "$REX_BLOCK" "$old" >/dev/null 2>&1
    return "$rc"
}

# fzf a file: enter opens it in nvim, ctrl-y copies its absolute path (unalias: a stale alias breaks the definition)
unalias f 2>/dev/null
f() {
    local sel
    sel=$(fzf --preview '~/.dotfiles/bash/preview.sh {}' --bind 'ctrl-o:accept,ctrl-y:execute(~/.dotfiles/bash/copy.sh --path {})+abort') || return
    nvim "$PWD/$sel"
}

alias bashr='source ~/.bash_profile'
reload_shells() {
    "$HOME/.dotfiles/rex/reload-shells.sh" "$@" || return
    [[ " $* " == *" -n "* || " $* " == *" --dry-run "* || " $* " == *" -h "* || " $* " == *" --help "* ]] ||
        source ~/.bash_profile
}
alias bbopen='nvim ~/.bash_profile'
alias bopen='nvim ~/.bashrc'
alias ebopen='nvim ~/external/.bashrc'
alias vi='nvim'
alias vim='nvim'
alias vopen='nvim ~/.config/nvim/init.lua'
source "$HOME/.dotfiles/bash/pictures.sh" # cat / bat show pictures
alias clear="TERM=xterm /usr/bin/clear" #terminals database is inaccessible
alias cls="clear && printf '\e[3J'"
alias pbcopy="perl -pe 'chomp if eof' | pbcopy"
alias cddot="cd ~/.dotfiles"
# profiling: shellprof help
alias shellprof='bash ~/.dotfiles/bash/shellprof.sh'
alias jira-doctor='$HOME/.config/bansho/jira/jira-doctor.sh'
alias ..="cd .."

if [ -f "$HOME/.dotfiles/bash/workflow.sh" ]; then
    source "$HOME/.dotfiles/bash/workflow.sh"
fi

alias ga='git add -u'
alias gs='git status'

# ---- history ----
HISTSIZE=100000
HISTFILESIZE=200000
HISTCONTROL=ignoreboth:erasedups
HISTTIMEFORMAT='%F %T  '
shopt -s histappend cdspell autocd globstar checkwinsize

# ---- readline (interactive only) ----
if [[ $- == *i* ]]; then
    bind 'set show-all-if-ambiguous on'
    bind 'set completion-ignore-case on'
    bind 'set colored-stats on'
    bind 'set mark-symlinked-directories on'
    # Up/Down: search history for what is already typed (Ctrl-R stays fzf)
    bind '"\e[A": history-search-backward'
    bind '"\e[B": history-search-forward'
fi

setdebug() {
    export PS4='+${BASH_SOURCE}:${LINENO}:${FUNCNAME[0]}(): '
    set -x
}
unsetdebug() {
    export PS4='+ '
    set +x
}

killshellcheck() {
    pkill -9 -i shellcheck
}

# Find what turns on `set -u` (breaks completion with "!ref: unbound variable"). Usage: findnounset
findnounset() {
    grep -rnE 'set (-[a-z]*u|-o nounset)' ~/.bashrc ~/.bash_profile ~/.profile ~/.dotfiles/bash ~/external/.bashrc ~/external/.bash_profile 2>/dev/null
}

oil() { nvim -c ":Oil"; }

# worktree: runs bash/worktree.sh (interactive Twigly worktrees) and cds into the ticket folder
worktree() { local d; d=$("$HOME/.dotfiles/bash/worktree.sh" "$@") && cd "$d"; }

# fzf any AeroSpace window and focus it
win() {
    aerospace list-windows --all |
        fzf --prompt='window> ' \
            --header='enter: focus | esc: cancel' \
            --bind='enter:execute($SHELL -c "aerospace focus --window-id {1}")+abort' \
            --bind='esc:abort'
}

# commands/config nvim calls (EXTERNAL_*, NVIM_CD_TARGETS, JIRA_URL)
if [ -f ~/.dotfiles/bash/external.sh ]; then
    source "$HOME/.dotfiles/bash/external.sh"
fi

[ -f "$HOME/.cargo/env" ] && . "$HOME/.cargo/env"

# source_init NAME ARGS...: source `NAME ARGS...` output, cached until the tool is upgraded (rebuild: rm -r ~/.cache/bash-init)
source_init() {
    local name="$1" bin cache="$HOME/.cache/bash-init/$1.bash"
    hash "$name" 2>/dev/null || return 0
    bin="${BASH_CMDS[$name]}"
    if [[ ! -s $cache || $bin -nt $cache || ${bin%/*} -nt $cache ]]; then
        mkdir -p "${cache%/*}"
        "$@" >"$cache.$$" && mv -f "$cache.$$" "$cache" || {
            rm -f "$cache.$$"
            return 0
        }
    fi
    # shellcheck source=/dev/null
    source "$cache"
}

# interactive only (skips nvim's `bash -lc` prefetches)
if [[ $- == *i* ]]; then
    # never record ~/Library in zoxide ($HOME = its default exclusion)
    export _ZO_EXCLUDE_DIRS="$HOME:$HOME/Library:$HOME/Library/*"
    source_init zoxide init bash
    source_init fzf --bash
fi

# opencode
export PATH="$HOME/.opencode/bin:$PATH"
export PATH="$HOME/.local/bin:$PATH" # claude, etc.

if [ -f "$HOME/.config/bansho/bin/utils.sh" ]; then
    source "$HOME/.config/bansho/bin/utils.sh"
fi

# re-link the aerospace config if the symlink is wrong or ~/.aerospace.toml shadows it
if [[ $- == *i* && "$(uname)" == Darwin && -f "$HOME/.dotfiles/setup.sh" ]]; then
    if [ "$(readlink "$HOME/.config/aerospace/aerospace.toml" 2>/dev/null)" != "$HOME/.dotfiles/aerospace/aerospace.toml" ] ||
        [ -e "$HOME/.aerospace.toml" ]; then
        bash "$HOME/.dotfiles/setup.sh" fix
    fi
fi
