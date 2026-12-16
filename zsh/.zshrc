# ~/.zshrc (tracked at ~/.dotfiles/zsh/.zshrc; ./setup.sh links it)
# Interactive Zsh config: aliases, functions, completion, vi-mode, starship, plugins.

# Machine-local overrides (not in this repo). Keep ~/external/.bashrc intact for
# Neovim's `bash -lc` and remote/bash tools; put Zsh overrides in ~/external/.zshrc.
if [[ -f "$HOME/external/.zshrc" ]]; then
    source "$HOME/external/.zshrc"
fi

# ---- functions ----

# List every AeroSpace window: id | app | workspace | layout | title
aerospacelist() {
    aerospace list-windows --all --format "%{window-id} | %{app-name} | %{workspace} | %{window-parent-container-layout} | %{window-title}"
}

# Restart AeroSpace to re-tile everything
refresh_aerospace() {
    pkill -x AeroSpace
    while pgrep -x AeroSpace >/dev/null; do sleep 0.1; done
    open -a AeroSpace && echo "AeroSpace restarted"
}

# Close Rex sessions by label (default $CLOSE_SPACES, override in ~/external/.zshrc); skips current session
#   close_spaces bansho quickterm
export CLOSE_SPACES="${CLOSE_SPACES:-bansho quickterm}"
close_spaces() {
    local -a names=("$@")
    # Zsh does not word-split unquoted vars by default; ${=...} opts in.
    (( ${#names[@]} )) || names=(${=CLOSE_SPACES})
    local json name id here
    json=$(rex ls --json) || return 1
    here=$(rex whoami --json 2>/dev/null | jq -r '.session_id // empty')
    for name in "${names[@]}"; do
        id=$(jq -r --arg n "$name" '.sessions[] | select(.label==$n) | .session_id' <<<"$json" | head -n1)
        if [[ -z "$id" ]]; then echo "close_spaces: no session named '$name'" >&2; continue; fi
        if [[ "$id" == "$here" ]]; then echo "close_spaces: skipping '$name' (you're in it)" >&2; continue; fi
        rex kill "$id" >/dev/null && echo "closed $name"
    done
}

# ssh in a Rex pane: label the pane with the host while connected (prefix+. renames by hand)
#   ssh media-stack
ssh() {
    [[ -n "${REX_BLOCK:-}" ]] || { command ssh "$@"; return; }
    local host old rc
    host=$(command ssh -G "$@" 2>/dev/null | awk '/^host /{print $2; exit}')
    old=$(rex block inspect "$REX_BLOCK" --json 2>/dev/null | jq -r '.block.label // ""')
    [[ -n "$host" ]] && rex block rename "$REX_BLOCK" "$host" >/dev/null 2>&1
    command ssh "$@"; rc=$?
    [[ -n "$host" ]] && rex block rename "$REX_BLOCK" "$old" >/dev/null 2>&1
    return "$rc"
}

# Preload at most 1 detached `claude` block per Rex session for DIR; `claude` (no args) pulls it to the foreground.
_claude_warm() {
    [[ -n "${REX_BLOCK:-}" ]] || return 0
    local dir="${1:-$PWD}" key label blocks b
    key=$(printf '%s' "$dir" | cksum | awk '{print $1}')
    label="claude@warm:$key"
    blocks=$(rex api call -s "$REX_BLOCK" session.list_blocks '{}' 2>/dev/null) || return 0
    if jq -e --arg l "$label" '.blocks[]? | select(.placement=="detached" and .label==$l)' <<<"$blocks" >/dev/null 2>&1; then
        return 0
    fi
    for b in $(jq -r '.blocks[]? | select(.placement=="detached" and (.label // "" | startswith("claude@warm:"))) | .block_id' <<<"$blocks"); do
        rex api call -s "$REX_BLOCK" block.close "$(jq -nc --arg id "$b" '{block_id:$id}')" >/dev/null 2>&1
    done
    rex api call -s "$REX_BLOCK" session.new_block "$(jq -nc --arg l "$label" --arg d "$dir" \
        '{flavor:"com.superlogical.terminal.shell",label:$l,options:{cwd:$d,command:["/bin/zsh","-lc","claude; exec zsh -l"],shell:"none",exit:{on_completion:true}}}')" >/dev/null 2>&1
}

claude() {
    if (( $# > 0 )) || [[ -z "${REX_BLOCK:-}" ]]; then
        command claude "$@"
        return
    fi
    local key label warm
    key=$(printf '%s' "$PWD" | cksum | awk '{print $1}')
    label="claude@warm:$key"
    warm=$(rex api call -s "$REX_BLOCK" session.list_blocks '{}' 2>/dev/null |
        jq -r --arg l "$label" '[.blocks[]? | select(.placement=="detached" and .label==$l)][0].block_id // empty')
    if [[ -n "$warm" ]]; then
        rex api call -s "$REX_BLOCK" session.move_block "$(jq -nc --arg b "$warm" --arg a "$REX_BLOCK" \
            '{block_id:$b,anchor_block_id:$a,direction:"horizontal",side:"after"}')" >/dev/null 2>&1 &&
        rex api call -s "$REX_BLOCK" session.set_block_label "$(jq -nc --arg b "$warm" '{block_id:$b,label:"claude"}')" >/dev/null 2>&1 &&
        rex api call -s "$REX_BLOCK" session.focus_block "$(jq -nc --arg b "$warm" '{block_id:$b}')" >/dev/null 2>&1 && {
            (_claude_warm "$PWD" >/dev/null 2>&1 &)
            exit 0
        }
    fi
    command claude
    local rc=$?
    (_claude_warm "$PWD" >/dev/null 2>&1 &)
    return "$rc"
}

# fzf a file: enter opens it in nvim, ctrl-y copies its absolute path
unalias f 2>/dev/null
f() {
    local sel
    sel=$(fzf --bind 'ctrl-y:execute(printf %s $PWD/{} | command pbcopy)+abort') || return
    nvim "$PWD/$sel"
}

setdebug() {
    PS4='+%N:%i:%_> '
    set -x
}
unsetdebug() {
    PS4='+%N:%i> '
    set +x
}

killshellcheck() {
    pkill -9 -i shellcheck
}

# Find what turns on `set -u` / `nounset`. Usage: findnounset
findnounset() {
    grep -rnE 'set (-[a-z]*u|-o nounset)|setopt.*nounset' \
        ~/.zshrc ~/.zprofile ~/.zshenv ~/.bashrc ~/.bash_profile \
        ~/.dotfiles/zsh ~/.dotfiles/bash ~/external/.*rc ~/external/.*profile 2>/dev/null
}

oil() { nvim -c ":Oil"; }

# worktree: runs bash/worktree.sh (interactive Twigly worktrees) and cds into the ticket folder
worktree() { local d; d=$("$HOME/.dotfiles/bash/worktree.sh" "$@") && cd "$d"; }

# sync-jira: retroactively/manually add all ~/jira/* folders to zoxide + ~/external/sesh-created.toml and refresh prefix+w
sync-jira() { "$HOME/.dotfiles/rex/pick.sh" --sync-jira && "$HOME/.dotfiles/rex/pick.sh" --refresh; }

# fzf any AeroSpace window and focus it
win() {
    aerospace list-windows --all |
        fzf --prompt='window> ' \
            --header='enter: focus | esc: cancel' \
            --bind='enter:execute($SHELL -c "aerospace focus --window-id {1}")+abort' \
            --bind='esc:abort'
}

# ---- aliases ----

alias zshr='source ~/.zprofile && source ~/.zshrc'
alias zzopen='nvim ~/.zprofile'
alias zopen='nvim ~/.zshrc'
alias ezopen='nvim ~/external/.zshrc'
# Keep muscle-memory bash* aliases pointing at the active Zsh files
alias bashr='source ~/.zprofile && source ~/.zshrc'
alias bbopen='nvim ~/.zprofile'
alias bopen='nvim ~/.zshrc'
alias ebopen='nvim ~/external/.zshrc'
# Reload this shell + every idle zsh/bash pane across all Rex sessions (-n: dry-run, --to-zsh: upgrade bash panes)
reload_shells() {
    "$HOME/.dotfiles/rex/reload-shells.sh" "$@" || return
    [[ " $* " == *" -n "* || " $* " == *" --dry-run "* || " $* " == *" -h "* || " $* " == *" --help "* ]] ||
        { source ~/.zprofile && source ~/.zshrc; }
}
alias vi='nvim'
alias vim='nvim'
alias vopen='nvim ~/.config/nvim/init.lua'
alias bat='bat --no-pager'
alias clear="TERM=xterm /usr/bin/clear" # terminals database is inaccessible
alias cls="clear && printf '\e[3J'"
alias pbcopy="perl -pe 'chomp if eof' | command pbcopy"
alias cddot="cd ~/.dotfiles"
alias shellprof='bash ~/.dotfiles/bash/shellprof.sh'
alias zshellprof='ZPROF=1 zsh -lic exit'
alias jira-doctor='$HOME/.config/bansho/jira/jira-doctor.sh'
alias ..="cd .."
alias ga='git add -u'
alias gs='git status'
# Zsh global pipe aliases (usable anywhere on a command line, e.g. `git diff C`)
alias -g C='| pbcopy'
alias -g J='| jq'
alias -g L='| less'

# Workflow helpers (ff, fs, funcsearch)
if [[ -f "$HOME/.dotfiles/zsh/workflow.zsh" ]]; then
    source "$HOME/.dotfiles/zsh/workflow.zsh"
fi

# Commands/config shared with nvim (already sourced by .zprofile for login shells)
if ! (( $+functions[EXTERNAL_PATHS_GLOBAL] )) && [[ -f "$HOME/.dotfiles/bash/external.sh" ]]; then
    source "$HOME/.dotfiles/bash/external.sh"
fi

if [[ -f "$HOME/.config/bansho/bin/utils.sh" ]]; then
    source "$HOME/.config/bansho/bin/utils.sh"
fi

# ---- history & shell options ----

HISTFILE="$HOME/.zsh_history"
HISTSIZE=100000
SAVEHIST=200000
setopt EXTENDED_HISTORY
setopt APPEND_HISTORY
setopt SHARE_HISTORY
setopt HIST_IGNORE_DUPS
setopt HIST_IGNORE_ALL_DUPS
setopt HIST_IGNORE_SPACE
setopt HIST_FIND_NO_DUPS
setopt HIST_REDUCE_BLANKS
setopt AUTO_CD
setopt AUTO_PUSHD
setopt PUSHD_IGNORE_DUPS
setopt PUSHD_SILENT
setopt INTERACTIVE_COMMENTS
setopt NO_NOMATCH              # pass unmatched globs literally like Bash (e.g. git show HEAD^, URLs)

# ---- vi-mode & line editor (replaces ~/.inputrc) ----

bindkey -v
export KEYTIMEOUT=2            # 20 ms Esc timeout (matches .inputrc keyseq-timeout)

# Cursor shape per vi mode: blinking bar in insert, blinking block in normal (matches .inputrc)
_zle_cursor_ins() { printf '\e[5 q'; }
_zle_cursor_cmd() { printf '\e[1 q'; }
zle-keymap-select() {
    case $KEYMAP in
        vicmd) _zle_cursor_cmd ;;
        viins|main) _zle_cursor_ins ;;
    esac
}
zle-line-init() { _zle_cursor_ins; }
zle -N zle-keymap-select
zle -N zle-line-init

# Backspace past vi-insert entry point + prefix history search on Up/Down
bindkey -M viins '^?' backward-delete-char
bindkey -M viins '^H' backward-delete-char
autoload -Uz up-line-or-beginning-search down-line-or-beginning-search
zle -N up-line-or-beginning-search
zle -N down-line-or-beginning-search
bindkey '^[[A' up-line-or-beginning-search
bindkey '^[[B' down-line-or-beginning-search
bindkey -M vicmd 'k' up-line-or-beginning-search
bindkey -M vicmd 'j' down-line-or-beginning-search

# Edit current command line in $EDITOR (nvim): press Esc then v
autoload -Uz edit-command-line
zle -N edit-command-line
bindkey -M vicmd 'v' edit-command-line

# Vim text objects on the command line (ci", di(, da[, etc.)
autoload -Uz select-bracketed select-quoted
zle -N select-quoted
zle -N select-bracketed
for km in viopp visual; do
    bindkey -M $km -- '-' vi-up-line-or-history
    for c in {a,i}${(s..)^:-\'\"\`\|,./:;=+@}; do
        bindkey -M $km $c select-quoted
    done
    for c in {a,i}${(s..)^:-'()[]{}<>bB'}; do
        bindkey -M $km $c select-bracketed
    done
done

# Ctrl-Z on an empty prompt runs `fg` (instant toggle between nvim and shell)
_zle_fg_toggle() {
    if [[ $#BUFFER -eq 0 ]]; then
        BUFFER="fg"
        zle accept-line -w
    else
        zle push-input -w
        zle clear-screen -w
    fi
}
zle -N _zle_fg_toggle
bindkey '^Z' _zle_fg_toggle
bindkey -M viins '^Z' _zle_fg_toggle
bindkey -M vicmd '^Z' _zle_fg_toggle

# Word-by-word autosuggestion accept (Alt-f / Alt-Right)
bindkey -M viins '^[f' forward-word
bindkey -M viins '^[[1;3C' forward-word

# ---- completion (compinit, cached daily) ----

[[ -d /opt/homebrew/share/zsh/site-functions ]] && fpath=(/opt/homebrew/share/zsh/site-functions $fpath)
[[ -d /opt/homebrew/share/zsh-completions ]] && fpath=(/opt/homebrew/share/zsh-completions $fpath)

autoload -Uz compinit
# Rebuild ~/.zcompdump at most once a day; use -C (cached) otherwise (~3 ms).
if [[ -f "$HOME/.zcompdump" && -z $(find "$HOME/.zcompdump" -mtime +1 2>/dev/null) ]]; then
    compinit -C
else
    compinit
fi

setopt COMPLETE_IN_WORD ALWAYS_TO_END
zstyle ':completion:*' matcher-list 'm:{a-zA-Z}={A-Za-z}' 'r:|[._-]=* r:|=*'
zstyle ':completion:*' list-colors "${(s.:.)LS_COLORS}"
zstyle ':completion:*' group-name ''
zstyle ':completion:*:descriptions' format '%F{yellow}-- %d --%f'

# fzf-tab: replace Tab completion menu with fzf + previews (must load after compinit, before autosuggestions)
if [[ -r /opt/homebrew/opt/fzf-tab/share/fzf-tab/fzf-tab.zsh ]]; then
    zstyle ':completion:*' menu no
    source /opt/homebrew/opt/fzf-tab/share/fzf-tab/fzf-tab.zsh
    zstyle ':fzf-tab:*' fzf-flags --bind=ctrl-y:accept
    zstyle ':fzf-tab:complete:cd:*' fzf-preview 'ls -la $realpath 2>/dev/null'
    zstyle ':fzf-tab:complete:*:*' fzf-preview 'if [[ -d $realpath ]]; then ls -la $realpath; elif [[ -f $realpath ]]; then bat --color=always --style=plain --line-range=:100 $realpath 2>/dev/null || head -n 100 $realpath; fi'
else
    zstyle ':completion:*' menu select
fi

# ---- cached tool init (rebuild: rm -r ~/.cache/zsh-init) ----

source_init() {
    local name="$1" bin cache="$HOME/.cache/zsh-init/$1.zsh"
    bin="${commands[$name]}"
    [[ -n "$bin" ]] || return 0
    if [[ ! -s $cache || $bin -nt $cache || ${bin:h} -nt $cache ]]; then
        mkdir -p "${cache:h}"
        "$@" >"$cache.$$" && mv -f "$cache.$$" "$cache" || {
            rm -f "$cache.$$"
            return 0
        }
    fi
    source "$cache"
}

source_init zoxide init zsh
source_init fzf --zsh
source_init starship init zsh

# In a multi-repo parent folder (e.g. ~/src, ~/jira/<folder>), pick a repo via fzf instead of asking to `git init`
lazygit() {
    if (( $# == 0 )); then
        "$HOME/.dotfiles/rex/git.sh" ui "$PWD"
    else
        command lazygit "$@"
    fi
}

# ---- Rex OSC 7 & Ghostty shell integration ----

if [[ -n ${REX_BLOCK-} ]]; then
    _rex_osc7() { printf '\e]7;file://%s%s\e\\' "${HOST:-$(hostname)}" "$PWD"; }
    precmd_functions+=(_rex_osc7)
fi

if [[ -n ${GHOSTTY_RESOURCES_DIR-} && -z ${GHOSTTY_SHELL_INTEGRATION_LOADED-} \
      && -r $GHOSTTY_RESOURCES_DIR/shell-integration/zsh/ghostty-integration ]]; then
    GHOSTTY_SHELL_INTEGRATION_LOADED=1
    source "$GHOSTTY_RESOURCES_DIR/shell-integration/zsh/ghostty-integration"
fi

# Daily Ghostty background photo (Eastern time); idempotent, ~50 ms.
[[ -x $HOME/.config/ghostty/rotate-bg.sh ]] && "$HOME/.config/ghostty/rotate-bg.sh" >/dev/null 2>&1

# Re-link AeroSpace config if the symlink is wrong or ~/.aerospace.toml shadows it
if [[ "$(uname)" == Darwin && -f "$HOME/.dotfiles/setup.sh" ]]; then
    if [[ "$(readlink "$HOME/.config/aerospace/aerospace.toml" 2>/dev/null)" != "$HOME/.dotfiles/aerospace/aerospace.toml" ]] ||
        [[ -e "$HOME/.aerospace.toml" ]]; then
        bash "$HOME/.dotfiles/setup.sh" fix
    fi
fi

# ---- Zsh plugins (installed via Homebrew / ./setup.sh deps; syntax-highlighting MUST be last) ----

if [[ -r /opt/homebrew/share/zsh-autosuggestions/zsh-autosuggestions.zsh ]]; then
    # Suggest from history first, then fall back to live Tab-completion (files/dirs/flags)
    ZSH_AUTOSUGGEST_STRATEGY=(history completion)
    source /opt/homebrew/share/zsh-autosuggestions/zsh-autosuggestions.zsh
    bindkey '^Y' autosuggest-accept
    bindkey -M viins '^Y' autosuggest-accept
fi

[[ -r /opt/homebrew/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh ]] &&
    source /opt/homebrew/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh

if [[ -n ${_zshprof_ps4+x} ]]; then
    unsetopt XTRACE
    exec 2>&3 3>&-
    PS4="$_zshprof_ps4"
    unset _zshprof_ps4 ZSHPROF
fi
if [[ -n ${ZPROF-} ]]; then
    zprof
fi
