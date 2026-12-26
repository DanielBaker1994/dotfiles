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

# fzf a file with right-hand preview: enter opens in nvim, ctrl-y copies its absolute path
unalias f 2>/dev/null
f() {
    local sel
    sel=$(fzf \
        --border-label=' ⏎ ^o nvim · ^y copy path ' --border-label-pos=3:bottom \
        --preview '~/.dotfiles/bash/preview.sh {}' \
        --preview-window='right:55%,<50(down,50%)' \
        --bind 'ctrl-o:accept,ctrl-y:execute-silent(~/.dotfiles/bash/copy.sh --path {})') || return
    nvim "$PWD/${sel#./}"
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

# ticketenv [DIR...]: write + allow the ticket .envrc (direnv) in each ~/jira/<TICKET> folder (default: all, or the one you are in)
#   ticketenv           every ~/jira/*      ticketenv ~/jira/PAY-1234
ticketenv() {
    local d
    if (( $# == 0 )); then
        [[ $PWD == $HOME/jira/* ]] && set -- "$HOME/jira/${${PWD#$HOME/jira/}%%/*}" || set -- "$HOME"/jira/*(/N)
    fi
    for d in "$@"; do "$HOME/.dotfiles/bash/worktree.sh" --envrc "$d"; done
}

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
source "$HOME/.dotfiles/bash/pictures.sh" # cat / bat show pictures
# cat → bat on a terminal; plain cat when piped/redirected (stdout not a tty)
cat() { if [[ -t 1 ]] && (( $+commands[bat] )); then bat "$@"; else command cat "$@"; fi }
alias clear="TERM=xterm /usr/bin/clear" # terminals database is inaccessible
alias cls="clear && printf '\e[3J'"
alias pbcopy="perl -pe 'chomp if eof' | command pbcopy"
alias cddot="cd ~/.dotfiles"
alias shellprof='bash ~/.dotfiles/bash/shellprof.sh'
alias zshellprof='ZPROF=1 zsh -lic exit'
alias jira-doctor='$HOME/.config/bansho/jira/jira-doctor.sh'
alias ..="cd .."
alias ga='git add -u'
# eza: ll = long list + git status column (M modified, N new); lt = two-level tree, skips .gitignore'd. ls stays /bin/ls.
alias ll='eza -la --git --icons=auto'
alias lt='eza -T -L2 --git-ignore --icons=auto'
alias gs='git status'

# Zsh suffix aliases: type a file path and hit Enter to open it directly.
# Executable scripts with a path (./foo.sh, /path/foo.py) or on $PATH still execute; bare filenames or non-executable scripts open in nvim.
_open_or_run() {
    local f=$1; shift
    if [[ $f == */* && -x $f ]]; then
        "$f" "$@"
    elif [[ $f != */* ]] && (( $+commands[$f] )); then
        command "$f" "$@"
    else
        nvim "$f" "$@"
    fi
}
alias -s {md,txt,lua,yml,yaml,toml,json,rs,go,ts,js,css,sql}=nvim
alias -s {sh,zsh,py}=_open_or_run
alias -s {pdf,html,png,jpg,jpeg,webp}=open

# Zsh named directories (`cd ~jira/foo`, `nvim ~dot/rex/init.lua`, `ls ~src/<Tab>`)
hash -d dot="$HOME/.dotfiles"
hash -d jira="$HOME/jira"
hash -d src="$HOME/src"
hash -d ext="$HOME/external"

# Smart batch rename: `mmv '*.txt' '*.md'` (use `-n` for dry-run)
autoload -Uz zmv
alias mmv='noglob zmv -W'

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
setopt EXTENDED_GLOB           # glob qualifiers: *(om[1,5]) newest 5, *(.) files, *(/) dirs, ^*.md exclude
setopt GLOB_STAR_SHORT         # **.lua shorthand for **/*.lua (recursive without the /)
setopt NUMERIC_GLOB_SORT       # file2 sorts before file10
setopt HIST_VERIFY             # expand !! / !$ onto the line for review before executing
setopt AUTO_PARAM_SLASH        # append trailing / when completing dir variables like ~jira/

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
# Ctrl-U / Ctrl-W delete past the insert point too (vi defaults stop where insert mode was last entered)
bindkey -M viins '^U' backward-kill-line
_zle_kill_word() { local WORDCHARS=; zle .backward-kill-word; }
zle -N _zle_kill_word
bindkey -M viins '^W' _zle_kill_word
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

# Ctrl-Z on an empty prompt runs `fg` (leading space keeps `fg` out of history via HIST_IGNORE_SPACE)
_zle_fg_toggle() {
    if [[ $#BUFFER -eq 0 ]]; then
        BUFFER=" fg"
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

# Word-by-word autosuggestion accept (Ctrl-Shift-W, Alt-f, Alt-Right)
bindkey -M viins '^[f' forward-word
bindkey -M viins '^[[1;3C' forward-word
bindkey -M viins '^[[87;6u' forward-word
bindkey -M viins '^[[119;6u' forward-word

# Alt-Q: stash half-typed command, run a quick check, then auto-restore it on the next prompt
bindkey -M viins '^[q' push-line-or-edit
bindkey -M vicmd '^[q' push-line-or-edit

# Alt-. : insert last argument of previous command (repeat to cycle backwards) in vi-insert mode
bindkey -M viins '^[.' insert-last-word

# Alt-D: fuzzy-jump through this shell's directory stack (`dirs -v`, built by AUTO_PUSHD)
_zle_dirstack() {
    local dir
    dir=$(dirs -pl | awk '!seen[$0]++' | fzf --prompt='dirstack> ' --preview 'ls -la {}' --preview-window=right:50%) || { zle redisplay; return; }
    cd -- "$dir" && zle reset-prompt
}
zle -N _zle_dirstack
bindkey -M viins '^[d' _zle_dirstack
bindkey -M vicmd '^[d' _zle_dirstack

# Alt-G: fuzzy-pick git modified/untracked files with live diff preview and insert at cursor
_zle_git_files() {
    local files
    files=$(git status --short 2>/dev/null | fzf -m --prompt='git-files> ' \
        --preview 'f=$(printf %s {} | cut -c4-); ~/.dotfiles/bash/preview.sh --pic "$f" || git diff --color=always -- "$f" 2>/dev/null | grep . || bat --color=always --style=plain --line-range=:120 "$f" 2>/dev/null' \
        --preview-window=right:60% | cut -c4-) || { zle redisplay; return; }
    LBUFFER+="${(j: :)${(@f)files}}"
    zle redisplay
}
zle -N _zle_git_files
bindkey -M viins '^[g' _zle_git_files
bindkey -M vicmd '^[g' _zle_git_files

# Alt-S: toggle `sudo ` at the start of the current command line
_zle_toggle_sudo() {
    if [[ $BUFFER == sudo\ * ]]; then
        BUFFER="${BUFFER#sudo }"
    else
        BUFFER="sudo $BUFFER"
        CURSOR=$((CURSOR + 5))
    fi
}
zle -N _zle_toggle_sudo
bindkey -M viins '^[s' _zle_toggle_sudo
bindkey -M vicmd '^[s' _zle_toggle_sudo

# ---- completion (compinit, cached daily) ----

# Append Homebrew site-functions AFTER Zsh's built-in fpath so Zsh's native `_git` wins
# (Homebrew's `_git` is a bash-completion wrapper that dumps all files+branches flat and breaks git-checkout/diff previews).
[[ -d /opt/homebrew/share/zsh/site-functions ]] && fpath=($fpath /opt/homebrew/share/zsh/site-functions)
[[ -d /opt/homebrew/share/zsh-completions ]] && fpath=($fpath /opt/homebrew/share/zsh-completions)

autoload -Uz compinit
# Rebuild ~/.zcompdump at most once a day (pure Zsh glob qualifier, no `find` fork; ~3 ms).
if [[ -f "$HOME/.zcompdump" && -z ~/.zcompdump(#qN.mh+24) ]]; then
    compinit -C
else
    compinit
fi

setopt COMPLETE_IN_WORD ALWAYS_TO_END
zstyle ':completion:*' matcher-list 'm:{a-zA-Z}={A-Za-z}' 'r:|[._-]=* r:|=*'
zstyle ':completion:*' list-colors "${(s.:.)LS_COLORS}"
zstyle ':completion:*' group-name ''
zstyle ':completion:*' use-cache on
zstyle ':completion:*' cache-path "$HOME/.cache/zsh/zcompcache"
zstyle ':completion:*:descriptions' format '%F{yellow}-- %d --%f'

# fzf-tab: replace Tab completion menu with fzf + previews (must load after compinit, before autosuggestions)
if [[ -r /opt/homebrew/opt/fzf-tab/share/fzf-tab/fzf-tab.zsh ]]; then
    zstyle ':completion:*' menu no
    # start clean if ~/external already loaded fzf / fzf-tab: else Tab skips fzf-tab or the two call each other forever
    (( ${+functions[disable-fzf-tab]} )) && disable-fzf-tab
    bindkey '^I' expand-or-complete
    unset fzf_default_completion
    source /opt/homebrew/opt/fzf-tab/share/fzf-tab/fzf-tab.zsh
    zstyle ':fzf-tab:*' fzf-flags --bind=ctrl-y:accept,ctrl-j:down,ctrl-k:up
    zstyle ':fzf-tab:complete:cd:*' fzf-preview 'ls -la $realpath 2>/dev/null'
    zstyle ':fzf-tab:complete:z:*' fzf-preview 'ls -la $realpath 2>/dev/null'
    zstyle ':fzf-tab:complete:git-(checkout|switch|merge|rebase|log|diff):*' fzf-preview \
        'git log --oneline --graph --color=always -25 $word 2>/dev/null || git diff --color=always -- $realpath 2>/dev/null || bat --color=always --style=plain --line-range=:80 $realpath 2>/dev/null'
    zstyle ':fzf-tab:complete:(kill|ps):argument-rest' fzf-preview 'ps -p $word -o pid,ppid,%cpu,%mem,etime,command= 2>/dev/null'
    zstyle ':fzf-tab:complete:(-command-|-parameter-|-brace-parameter-|export|unset):*' fzf-preview 'echo ${(P)word}'
    zstyle ':fzf-tab:complete:*:*' fzf-preview '[[ -e $realpath ]] && ~/.dotfiles/bash/preview.sh $realpath'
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

# never record ~/Library in zoxide ($HOME = its default exclusion)
export _ZO_EXCLUDE_DIRS="$HOME:$HOME/Library:$HOME/Library/*"
source_init zoxide init zsh
source_init fzf --zsh
# atuin AFTER fzf: it takes Ctrl-R (full-screen search: per-directory filter, exit code, duration). Up-arrow stays your prefix search.
source_init atuin init zsh --disable-up-arrow
# direnv: cd into a folder with an allowed .envrc (e.g. ~/jira/PAY-1234) loads its env, leaving unloads it
source_init direnv hook zsh
source_init starship init zsh

# fzf-git: Ctrl-G Ctrl-H commits, Ctrl-G Ctrl-S stashes, Ctrl-G Ctrl-T tags, Ctrl-G Ctrl-B branches, Ctrl-G Ctrl-F files, Ctrl-G Ctrl-R remotes
[[ -r $HOME/.local/share/fzf-git/fzf-git.sh ]] && source "$HOME/.local/share/fzf-git/fzf-git.sh"

# Transient prompt: once you press Enter, the finished prompt collapses to a bare `❯` (scrollback stays short; the live prompt is untouched)
_transient_line_finish() {
    local p=$PROMPT r=$RPROMPT
    PROMPT='%F{green}❯%f '
    RPROMPT=''
    zle .reset-prompt
    zle -R
    PROMPT=$p RPROMPT=$r
}
zle -N zle-line-finish _transient_line_finish

# In a multi-repo parent folder (e.g. ~/src, ~/jira/<folder>), pick a repo via fzf instead of asking to `git init`
lazygit() {
    if (( $# == 0 )); then
        "$HOME/.dotfiles/rex/git.sh" ui "$PWD"
    else
        command lazygit "$@"
    fi
}

# ---- Rex OSC 7 + OSC 133 semantic prompt marks & Ghostty shell integration ----

if [[ -n ${REX_BLOCK-} ]]; then
    # Program status (OSC 7501): a command that runs >= REX_STATUS_MIN s spins on its tab, then leaves
    # done / error behind (Rex shows them as its own notification).
    # Interactive programs are skipped: they'd spin for as long as they're open.
    zmodload zsh/datetime
    : ${REX_STATUS_MIN:=10}
    _rex_status_skip=(nvim vim vi lazygit less more man htop btop top ssh fzf f ff tig claude codex opencode agy)
    _rex_last_cmd_ran=0 _rex_cmd="" _rex_cmd_start=0
    _rex_precmd() {
        local rc=$?
        if (( _rex_last_cmd_ran )); then
            printf '\e]133;D;%d\e\\' "$rc"
            _rex_last_cmd_ran=0
            local took=$(( EPOCHSECONDS - _rex_cmd_start ))
            if [[ -n $_rex_cmd ]] && (( took >= REX_STATUS_MIN )); then
                local st=done msg="${_rex_cmd[1,120]} · ${took}s"
                (( rc == 130 )) && st=idle                  # Ctrl-C: you were there
                (( rc != 0 && rc != 130 )) && st=error msg="${_rex_cmd[1,120]} · exit $rc · ${took}s"
                printf '\e]7501;state=%s:app=zsh:msg=%s\e\\' "$st" "$(print -rn -- "${msg//[[:cntrl:]]/ }" | base64 | tr -d '\n')"
            fi
        fi
        printf '\e]7;file://%s%s\e\\' "${HOST:-$(hostname)}" "$PWD"
        printf '\e]133;A\e\\'
    }
    _rex_preexec() {
        _rex_last_cmd_ran=1 _rex_cmd_start=$EPOCHSECONDS _rex_cmd=$1
        local first=${${(z)1}[1]}
        (( ${_rex_status_skip[(Ie)${first:t}]} )) && _rex_cmd=""
        [[ -n $_rex_cmd ]] && printf '\e]7501;state=working:app=zsh\e\\'
        printf '\e]133;C\e\\'
    }
    # Claude Code draws images inline (Rex speaks the kitty graphics protocol)
    export CLAUDE_CODE_FORCE_TERMINAL_IMAGES=1
    precmd_functions+=(_rex_precmd)
    preexec_functions+=(_rex_preexec)
fi

if [[ -n ${GHOSTTY_RESOURCES_DIR-} && -z ${GHOSTTY_SHELL_INTEGRATION_LOADED-} \
      && -r $GHOSTTY_RESOURCES_DIR/shell-integration/zsh/ghostty-integration ]]; then
    GHOSTTY_SHELL_INTEGRATION_LOADED=1
    source "$GHOSTTY_RESOURCES_DIR/shell-integration/zsh/ghostty-integration"
fi

# Daily Ghostty background photo (Eastern time); only when running inside Ghostty.
[[ -n ${GHOSTTY_RESOURCES_DIR-} && -x $HOME/.config/ghostty/rotate-bg.sh ]] && "$HOME/.config/ghostty/rotate-bg.sh" >/dev/null 2>&1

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
    # Esc drops the suggestion; space / l in normal mode only move the cursor (accept: Ctrl-Y, Right)
    ZSH_AUTOSUGGEST_CLEAR_WIDGETS+=(vi-cmd-mode)
    ZSH_AUTOSUGGEST_ACCEPT_WIDGETS=(${ZSH_AUTOSUGGEST_ACCEPT_WIDGETS:#vi-forward-char})
    bindkey '^Y' autosuggest-accept
    bindkey -M viins '^Y' autosuggest-accept
fi

# you-should-use: typing `git status` prints a hint to use your alias `gs`
[[ -r /opt/homebrew/share/zsh-you-should-use/you-should-use.plugin.zsh ]] &&
    source /opt/homebrew/share/zsh-you-should-use/you-should-use.plugin.zsh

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

# seshreload: reload Rex init.lua, rebuild prefix+w rows, close stale warm popups (usage: seshreload)
seshreload() {
    rex api call server.config_reload '{}' && ~/.dotfiles/rex/pick.sh --refresh >/dev/null 2>&1
    rex do /dev/stdin <<'LUA'
for _, s in ipairs((rex.call("session.list") or {}).sessions or {}) do
  rex.call("session.attach", { session_id = s.session_id })
  for _, b in ipairs((rex.call("session.list_blocks", { session_id = s.session_id }) or {}).blocks or {}) do
    if b.placement == "detached" and (b.label or ""):match("^%a+@") then rex.call("block.close", { session_id = s.session_id, block_id = b.block_id }) end
  end
end
LUA
}
