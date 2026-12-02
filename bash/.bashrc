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

# close herdr spaces by label (default $CLOSE_SPACES, override in ~/external/.bashrc); skips the focused one
#   close_spaces bansho quickterm
export CLOSE_SPACES="${CLOSE_SPACES:-bansho quickterm}"
close_spaces() {
    local -a names=("$@")
    # shellcheck disable=SC2206  # intentional word splitting of the env var
    ((${#names[@]})) || names=($CLOSE_SPACES)
    local json name id focused
    json=$(herdr workspace list) || return 1
    for name in "${names[@]}"; do
        id=$(jq -r --arg n "$name" '.result.workspaces[] | select(.label==$n) | .workspace_id' <<<"$json" | head -n1)
        if [ -z "$id" ]; then
            echo "close_spaces: no workspace named '$name'" >&2
            continue
        fi
        focused=$(jq -r --arg n "$name" '.result.workspaces[] | select(.label==$n) | .focused' <<<"$json" | head -n1)
        if [ "$focused" = true ]; then
            echo "close_spaces: skipping '$name' (focused)" >&2
            continue
        fi
        herdr workspace close "$id" >/dev/null && echo "closed $name"
    done
}

# fzf a file: enter opens it in nvim, ctrl-y copies its absolute path (unalias: a stale alias breaks the definition)
unalias f 2>/dev/null
f() {
    local sel
    sel=$(fzf --bind 'ctrl-y:execute(printf %s $PWD/{} | command pbcopy)+abort') || return
    nvim "$PWD/$sel"
}

alias bashr='source ~/.bash_profile'
alias bbopen='nvim ~/.bash_profile'
alias bopen='nvim ~/.bashrc'
alias ebopen='nvim ~/external/.bashrc'
alias vi='nvim'
alias vim='nvim'
alias vopen='nvim ~/.config/nvim/init.lua'
alias bat='bat --no-pager'
alias clear="TERM=xterm /usr/bin/clear" #terminals database is inaccessible
alias cls="clear && printf '\e[3J'"
alias pbcopy="perl -pe 'chomp if eof' | pbcopy"
alias cddot="cd ~/.dotfiles"
# profiling: shellprof help / herdrprof help
alias shellprof='bash ~/.dotfiles/bash/shellprof.sh'
alias herdrprof='bash ~/.dotfiles/herdr/herdr-prof.sh'
[ -f "$HOME/.dotfiles/bash/aliases-backup.sh" ] && source "$HOME/.dotfiles/bash/aliases-backup.sh"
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

oil() { nvim -c ":Oil"; }

# worktree: asks for a ticket name, pick repos (tab = several), makes ~/jira/NAME/<repo> worktrees, cds there
#   worktree            (interactive)    worktree PAY-1234 bansho twigly
worktree() {
    local name d repos=()
    if (($#)); then
        name=$1 && shift && repos=("$@")
    else
        read -rp "ticket name: " name && [[ -n $name ]] || return
        mapfile -t repos < <(sed -n 's/^path = "\(.*\)"/\1/p' ~/external/twigly.toml |
            fzf --multi --prompt="repos for $name (tab = several) > ")
        ((${#repos[@]})) || return
    fi
    d=$("$HOME/.dotfiles/sesh/connect-herdr.sh" worktree "$name" "${repos[@]}") && cd "$d"
}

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

# install_apps / install_bansho / install_twigly / install_murmur wrappers
if [ -f "$HOME/.dotfiles/bash/apps.sh" ]; then
    source "$HOME/.dotfiles/bash/apps.sh"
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
    source_init zoxide init bash
    source_init fzf --bash
fi

# opencode
export PATH="$HOME/.opencode/bin:$PATH"
export PATH="$HOME/.local/bin:$PATH" # herdr, claude, etc.

if [ -f "$HOME/.config/bansho/bin/utils.sh" ]; then
    source "$HOME/.config/bansho/bin/utils.sh"
fi

# re-link the aerospace config if the symlink is wrong or ~/.aerospace.toml shadows it
if [[ $- == *i* && "$(uname)" == Darwin && -f "$HOME/.dotfiles/symlinks.sh" ]]; then
    if [ "$(readlink "$HOME/.config/aerospace/aerospace.toml" 2>/dev/null)" != "$HOME/.dotfiles/aerospace/aerospace.toml" ] ||
        [ -e "$HOME/.aerospace.toml" ]; then
        bash "$HOME/.dotfiles/symlinks.sh" --fix
    fi
fi
