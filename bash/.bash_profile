#!/usr/bin/env bash

# Startup profiler hook: `shellprof` (bash/shellprof.sh) starts a login shell
# with BASHPROF=FILE; every line from here to the bottom of this file
# (.bashrc and ~/external/* included) is traced into FILE with a timestamp.
if [[ -n ${BASHPROF:-} && -n ${EPOCHREALTIME:-} ]]; then
    _bashprof_ps4="$PS4"
    exec {BASH_XTRACEFD}>>"$BASHPROF"
    PS4='+${EPOCHREALTIME}	${BASH_SOURCE[0]:-?}:${LINENO}	${FUNCNAME[0]:-}	'
    set -x
fi

# Machine-local overrides kept outside this repo. Sourced first so it can seed
# PATH and exports before the rest of this file runs. It is expected to be
# machine-specific and may not exist at all, so guard the source.
if [ -f "$HOME/external/.bash_profile" ]; then
    source "$HOME/external/.bash_profile"
fi

# brew paths are added by `brew shellenv` below; keep texbin + mason here.
export PATH=$HOME/.local/bin:/Library/TeX/texbin:$HOME/.local/share/nvim/mason/bin:$PATH # ~/.local/bin holds claude
export XDG_CONFIG_HOME="$HOME/.config"

# .bashrc (sourced below) and starship call brew-installed tools (zoxide, fzf,
# starship) before `brew shellenv` runs at the bottom, and a fresh login shell
# has no /opt/homebrew/bin yet -> "command not found" until the terminal inherits it.
export PATH="/opt/homebrew/bin:/opt/homebrew/sbin:$PATH"

export PKG_CONFIG_PATH=/opt/homebrew/lib/pkgconfig/:$PKG_CONFIG_PATH
export FZF_DEFAULT_OPTS="--height=40% --layout=reverse --info=inline --border --margin=1 --padding=1 --bind 'ctrl-n:down,ctrl-p:up'"
# Ctrl-R widget-only bindings (fzf's bash integration reads FZF_CTRL_R_OPTS):
# Ctrl-Y copies the highlighted history entry to the clipboard and closes.
# The history line is "number<TAB>command", so the leading number is stripped.
# NOTE: use execute (sync), NOT execute-silent — silent is async and +abort
# kills the copy before pbcopy finishes. `command pbcopy` sidesteps any
# pbcopy alias. Add more bindings by extending the --bind list, e.g.
#   --bind "ctrl-y:...,ctrl-l:execute(...)"
export FZF_CTRL_R_OPTS='--bind "ctrl-y:execute(printf %s {} | sed -E '\''s/^[0-9]+[[:space:]]+//'\'' | command pbcopy)+abort"'
# What fzf lists: ripgrep so .gitignore / .ignore / .rgignore are respected.
# Runs in the current directory on every invocation, so it's dynamic.
export FZF_DEFAULT_COMMAND='rg --files --hidden --follow --glob "!.git"'

export DOTDIR="$HOME/.dotfiles"

export ASSET_PICTURES_DIRECTORY_GLOBAL="$HOME/Documents/AssetsScreenshots"
export NERDFONT_PATH_GLOBAL="$HOME/Library/Fonts/HackNerdFont-Regular.ttf"
export DEV_NOTES="$HOME/Desktop/DevNotes"
export DEV_WORKSPACE="$DEV_NOTES/Workspace"

#much nicer man pages from neovim
export MANPAGER="nvim +Man!"

# Default editor: macOS /usr/bin/vi has no clipboard config; nvim sets
# clipboard=unnamedplus in init.lua, so yanks there reach the system clipboard.
export EDITOR=nvim
export VISUAL=nvim

if [[ -f $HOME/.bashrc ]]; then
    source "$HOME/.bashrc"
fi

[[ $- == *i* ]] && eval "$(starship init bash)"

# Rex: report the folder on each prompt (OSC 7), so tab names (rex/tabs.lua) and new splits follow cd
if [[ $- == *i* && -n ${REX_BLOCK-} ]]; then
    _rex_osc7() { printf '\e]7;file://%s%s\e\\' "$HOSTNAME" "$PWD"; }
    PROMPT_COMMAND="_rex_osc7${PROMPT_COMMAND:+;$PROMPT_COMMAND}"
fi

# Ghostty shell integration (prompt marks, notify-on-command-finish,
# jump_to_prompt). Auto-injection only reaches the shell Ghostty spawns, not
# Rex pane shells, so source it by hand. Sourced after starship so its
# PROMPT_COMMAND hook runs last; no-op outside Ghostty or if already loaded.
if [[ $- == *i* && -n ${GHOSTTY_RESOURCES_DIR-} && -z ${_ghostty_executing+x} \
      && -r $GHOSTTY_RESOURCES_DIR/shell-integration/bash/ghostty.bash ]]; then
    source "$GHOSTTY_RESOURCES_DIR/shell-integration/bash/ghostty.bash"
fi

# Daily Ghostty background photo (Eastern time). Idempotent, ~50 ms; moves
# ghostty/images/current.jpg and reloads Ghostty only when the day changed.
[[ $- == *i* && -x $HOME/.config/ghostty/rotate-bg.sh ]] \
    && "$HOME/.config/ghostty/rotate-bg.sh" >/dev/null 2>&1

# Must go last or usr bin will come before home brew and then path which fild old bash.
# This is the output of `brew shellenv`, pasted in: running brew for it cost
# ~570 ms per shell on the work machine (shellprof). Its output never changes;
# if a brew update ever adds a line, re-paste from:
#   env -i HOME=$HOME PATH=/usr/bin:/bin /opt/homebrew/bin/brew shellenv
export HOMEBREW_PREFIX="/opt/homebrew"
export HOMEBREW_CELLAR="/opt/homebrew/Cellar"
export HOMEBREW_REPOSITORY="/opt/homebrew"
export PATH="/opt/homebrew/bin:/opt/homebrew/sbin${PATH+:$PATH}"
[ -z "${MANPATH-}" ] || { export MANPATH="${MANPATH%"${MANPATH##*[!:]}"}"; export MANPATH=":${MANPATH#"${MANPATH%%[!:]*}"}"; }
export INFOPATH="/opt/homebrew/share/info:${INFOPATH:-}"

# end of the BASHPROF trace (hook at the top); unsetting the fd closes it
if [[ -n ${_bashprof_ps4+x} ]]; then
    set +x
    unset BASH_XTRACEFD BASHPROF
    PS4="$_bashprof_ps4"
    unset _bashprof_ps4
fi

if [[ $- == *i* ]]; then
    # bash-completion 1.3 sources all 218 files in etc/bash_completion.d up
    # front (~90 ms of a ~130 ms startup, shellprof). Load it on the first Tab
    # for a command with no spec instead; returning 124 makes readline retry
    # with the specs it just defined.
    if [[ -s $HOMEBREW_PREFIX/etc/profile.d/bash_completion.sh ]]; then
        _lazy_bash_completion() {
            complete -r -D
            . "$HOMEBREW_PREFIX/etc/profile.d/bash_completion.sh"
            unset -f _lazy_bash_completion
            return 124
        }
        complete -D -F _lazy_bash_completion -o bashdefault -o default
    fi
    complete -F _starship -o nosort -o bashdefault -o default starship
fi
