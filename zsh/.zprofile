# ~/.zprofile (tracked at ~/.dotfiles/zsh/.zprofile; ./setup.sh links it)
# Login-shell environment: PATH, exports, Homebrew. Interactive config lives in ~/.zshrc.

# Startup profiler hooks:
#   `shellprof [trace]` sets ZSHPROF=FILE to xtrace every startup line into FILE.
#   `ZPROF=1 zsh -lic exit` (or `shellprof zprof`) prints Zsh's function-level zprof table.
if [[ -n ${ZSHPROF-} ]]; then
    zmodload zsh/datetime
    setopt PROMPT_SUBST
    _zshprof_ps4="$PS4"
    PS4='+$EPOCHREALTIME	%x:%I	${funcstack[1]:-}	'
    exec 3>&2 2>>"$ZSHPROF"
    setopt XTRACE
fi
if [[ -n ${ZPROF-} ]]; then
    zmodload zsh/zprof
fi

# Deduplicate PATH automatically (Zsh built-in).
typeset -U path PATH fpath FPATH

# Homebrew env, pasted in so we skip ~570 ms of `brew shellenv` per shell.
# Re-generate if brew ever changes it:
#   env -i HOME=$HOME PATH=/usr/bin:/bin /opt/homebrew/bin/brew shellenv
export HOMEBREW_PREFIX="/opt/homebrew"
export HOMEBREW_CELLAR="/opt/homebrew/Cellar"
export HOMEBREW_REPOSITORY="/opt/homebrew"
[ -z "${MANPATH-}" ] || { export MANPATH="${MANPATH%"${MANPATH##*[!:]}"}"; export MANPATH=":${MANPATH#"${MANPATH%%[!:]*}"}"; }
export INFOPATH="/opt/homebrew/share/info:${INFOPATH:-}"

path=(
    "$HOME/.local/bin"
    "$HOME/.opencode/bin"
    "/opt/homebrew/bin"
    "/opt/homebrew/sbin"
    "/Library/TeX/texbin"
    "$HOME/.local/share/nvim/mason/bin"
    $path
)
export PATH

export XDG_CONFIG_HOME="$HOME/.config"
export PKG_CONFIG_PATH="/opt/homebrew/lib/pkgconfig/${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"

export FZF_DEFAULT_OPTS="--height=40% --layout=reverse --info=inline --border --margin=1 --padding=1 --bind 'ctrl-n:down,ctrl-p:up,ctrl-j:down,ctrl-k:up'"
# Ctrl-R widget: Ctrl-Y copies the highlighted history command (stripping leading
# history number + optional '*' from Zsh `fc -rl`) to the clipboard and closes.
export FZF_CTRL_R_OPTS='--bind "ctrl-y:execute-silent(printf %s {} | sed -E '\''s/^[[:space:]]*[0-9]+\*?[[:space:]]+//'\'' | /usr/bin/pbcopy)"'
export FZF_DEFAULT_COMMAND='fd --type f --hidden --follow --exclude .git'
export FZF_CTRL_T_COMMAND="$FZF_DEFAULT_COMMAND"
export FZF_CTRL_T_OPTS='--header="⏎ insert · ^y copy abs path · ^n/^p ^j/^k move" --preview "if [ -d {} ]; then ls -la {}; else bat --color=always --style=plain --line-range=:120 {} 2>/dev/null || head -n 120 {}; fi" --preview-window=right:55% --bind '\''ctrl-y:execute-silent(p={}; p=${p#./}; case "$p" in /*) ;; *) p="$PWD/$p" ;; esac; printf %s "$p" | /usr/bin/pbcopy)'\'''
export FZF_ALT_C_COMMAND='fd --type d --hidden --follow --exclude .git'
export FZF_ALT_C_OPTS='--header="⏎ cd · ^y copy abs path · ^n/^p ^j/^k move" --preview "ls -la {}" --preview-window=right:50% --bind '\''ctrl-y:execute-silent(p={}; p=${p#./}; case "$p" in /*) ;; *) p="$PWD/$p" ;; esac; printf %s "$p" | /usr/bin/pbcopy)'\'''

export DOTDIR="$HOME/.dotfiles"
export ASSET_PICTURES_DIRECTORY_GLOBAL="$HOME/Documents/AssetsScreenshots"
export NERDFONT_PATH_GLOBAL="$HOME/Library/Fonts/HackNerdFont-Regular.ttf"
export DEV_NOTES="$HOME/Desktop/DevNotes"
export DEV_WORKSPACE="$DEV_NOTES/Workspace"

export MANPAGER="nvim +Man!"
export EDITOR=nvim
export VISUAL=nvim

[[ -f "$HOME/.cargo/env" ]] && source "$HOME/.cargo/env"

# Commands/config consumed by nvim via `zsh -lc` (EXTERNAL_*, NVIM_CD_TARGETS, JIRA_URL).
# Sourced here (not just .zshrc) because non-interactive `zsh -lc` reads .zprofile, not .zshrc.
if [[ -f "$HOME/.dotfiles/bash/external.sh" ]]; then
    source "$HOME/.dotfiles/bash/external.sh"
fi

# Machine-local login overrides kept outside this repo (sourced last so they can
# override PATH, JIRA_URL, NVIM_CD_TARGETS, EXTERNAL_PATHS_GLOBAL, etc.).
if [[ -f "$HOME/external/.zprofile" ]]; then
    source "$HOME/external/.zprofile"
fi

# Drop non-existent dirs and stray files (e.g. stale /etc/paths entries) from PATH.
path=($^path(N-/))
export PATH
