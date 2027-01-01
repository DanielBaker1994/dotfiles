# External commands & config consumed by nvim via `bash -lc`.
#
# Keep the Lua side in sync: ~/.dotfiles/nvim/lua/bash_external/
# (each of these has a matching module there that prefetches/caches the value).
#
# Sourced by ~/.dotfiles/bash/.bashrc.

# Used by nvim :Jira (lua/bash_external/jira.lua) to build the ticket link.
# The ticket prefix (e.g. JT) is prompted for once by nvim and cached in
# nvim/lua/user/jira_prefix.lua (gitignored) — see lua/user/workspace.lua.
export JIRA_URL="https://sudosignup.atlassian.net"

# Used by nvim <leader>pi (lua/bash_external/asset_pictures_dir.lua).
# (ASSET_PICTURES_DIRECTORY_GLOBAL is exported in .bash_profile.)

# Used by nvim Telescope greps (lua/bash_external/external_paths.lua).
# Specifying dot files is an ugly trick to show hidden files in rip grep
# without having to enable all of them.
function EXTERNAL_PATHS_GLOBAL() {
    quickpaths=(
        "$DOTDIR"
        "$DOTDIR/zsh/.zshrc"
        "$DOTDIR/zsh/.zprofile"
        "$DOTDIR/zsh/workflow.zsh"
        "$DOTDIR/bash/.bashrc"
        "$DOTDIR/bash/.inputrc"
        "$DOTDIR/bash/.bash_profile"
        "$DOTDIR/bash/external.sh"
        "$DOTDIR/clang/.clang-format"
    )
    echo "${quickpaths[@]}"
}

# Used by nvim Cd targets (lua/bash_external/cd_targets.lua).
# Each workspace root is a block of `key=value` lines separated by a blank line:
#   root=          base dir where this workspace lives
#   children=true  each direct child folder under root (e.g. ~/jira/<folder>) is a workspace
function NVIM_CD_TARGETS() {
    cat <<EOF
root=$HOME/jira
children=true

root=$HOME/.dotfiles
top=.
nvim=nvim
bash=bash
EOF
}

# Markdown → html/pdf/png, email, Confluence, polish: mdgen (~/.local/bin/mdgen → markdown_generator/mdgen.py).
#   mdgen build NOTE.md [OUT] [--open html|pdf|none]   mdgen email NOTE.md   mdgen confluence NOTE.md   mdgen test
