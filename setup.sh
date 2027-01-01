#!/usr/bin/env bash
# setup.sh: the ONLY setup/install/check script for this repo. Never add another; add a subcommand here.
#   ./setup.sh               menu: every item ✔/✘; pick (enter = every ✘), see the commands, confirm
#   ./setup.sh -y [CMD]      same, every question answered yes (menu: fixes every ✘)
#   ./setup.sh check         read-only: dependencies first, then symlinks, ~/external, Rex, worktrees
#   ./setup.sh install       everything, no questions: dependencies, symlinks, Rex, apps, macOS tweaks
#   ./setup.sh plan          print every command `install` would run, change nothing (also: ./setup.sh plan apps)
#   ./setup.sh deps          brew install every missing dependency (the DEPS table below)
#   ./setup.sh theme         import + select the Rex Tokyo Night theme; output also copied to the clipboard
#   ./setup.sh fix           repair symlinks, create missing ~/external files (dotfiles.toml, rex/ssh-hosts.toml), Rex settings
#   ./setup.sh node          npm install the markdown node helpers (log: ~/.local/share/markdown_generator/npm-install.log)
#   ./setup.sh apps lens     install/update ONE app: bansho | twigly | dbVoiceAnywhere | lens | dbDB (several: apps lens twigly)
#   ./setup.sh apps          all five.  The browser downloads the zip to ~/Downloads; ~/external settings are kept
#   ./setup.sh apps ~/Downloads/Lens.zip   install a zip you already have
#   ./setup.sh remote HOST   OSC 52 clipboard for vim on a remote box (yanks land in the Mac clipboard)
#   ./setup.sh sudo-cache    one sudo password lasts 60 min in every terminal (off: sudo rm /etc/sudoers.d/dotfiles)
#   ./setup.sh configs [NAME] where every config + log lives (configs.toml), what is missing; --raw: for scripts
#   ./setup.sh logs [NAME]   every log file (dotfiles, bansho, twigly, dbVoiceAnywhere, lens, dbDB); NAME: its last 40 lines
#   ./setup.sh test          regression checks: mdgen.py test (--update records a new baseline) + rex/test_copy_path.py + rex/test_newsession.sh + rex/test_history.lua
set -uo pipefail
DOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BACKUP_PREFIX="${BACKUP_PREFIX:-/tmp/backup_configs}"
# Every dependency, in one place. A new tool a config/script needs = one line here; nothing else.
#   WHAT (command, or a path for apps/fonts) | brew formula, "cask:NAME", or "-" (manual) | what needs it
DEPS=(
    "git|git|everything"
    "gh|gh|setup.sh: newest app release tag, private repos too (gh auth login once)"
    "/Applications/Rex.app|-|terminal + multiplexer, ~/.config/rex/init.lua (https://www.superlogical.com/rex)"
    "/Applications/Ghostty.app|cask:ghostty|terminal"
    "/Applications/AeroSpace.app|cask:nikitabobko/tap/aerospace|window tiling"
    "borders|felixkratz/formulae/borders|window borders (aerospace)"
    "$HOME/Library/Fonts/HackNerdFont-Regular.ttf|cask:font-hack-nerd-font|terminal + markdown font"
    "sesh|sesh|Rex prefix+w: sessions from sesh.toml"
    "zoxide|zoxide|cd, Rex prefix+w folders"
    "fzf|fzf|Rex prefix+n/a, worktree, ff"
    "jq|jq|Rex prefix+w, setup.sh"
    "claude|-|nvim <leader>mdr email agent (curl -fsSL https://claude.ai/install.sh | bash)"
    "bat|bat|ff preview"
    "chafa|chafa|pictures in the terminal: cat / bat x.png, fzf previews (bash/preview.sh)"
    "fd|fd|fzf Ctrl-T / Alt-C file & dir search (zsh/.zprofile)"
    "rg|ripgrep|nvim search"
    "nvim|neovim|editor"
    "lazygit|lazygit|Rex prefix+g, nvim <leader>lg/<leader>gh (rex/git.sh)"
    "starship|starship|prompt"
    "/opt/homebrew/share/zsh-autosuggestions/zsh-autosuggestions.zsh|zsh-autosuggestions|zsh inline history suggestions"
    "/opt/homebrew/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh|zsh-syntax-highlighting|zsh live command highlighting"
    "/opt/homebrew/opt/fzf-tab/share/fzf-tab/fzf-tab.zsh|fzf-tab|zsh fzf completion menu"
    "atuin|atuin|zsh Ctrl-R history search (per-directory, exit code, duration)"
    "direnv|direnv|per-ticket env: ~/jira/<TICKET>/.envrc (worktree.sh writes it)"
    "eza|eza|ll / lt aliases (git status column, tree)"
    "delta|git-delta|git diff pager (git/config), lazygit side-by-side diff (lazygit/config.yml)"
    "/opt/homebrew/share/zsh-you-should-use/you-should-use.plugin.zsh|zsh-you-should-use|zsh reminds you of an alias you skipped"
    "$HOME/.local/share/fzf-git/fzf-git.sh|url:https://raw.githubusercontent.com/junegunn/fzf-git.sh/main/fzf-git.sh|zsh Ctrl-G Ctrl-H/S/T commit, stash, tag pickers"
    "python3|python|mdgen (markdown)"
    "pandoc|pandoc|mdgen"
    "weasyprint|weasyprint|mdgen PDF"
    "pdftoppm|poppler|mdgen PNG preview"
    "magick|imagemagick|mdgen PNG preview"
    "node|node|mdgen mermaid, math, email"
    "/Applications/Google Chrome.app|cask:google-chrome|mdgen mermaid, email"
)
MDGEN="$DOT/markdown_generator/mdgen.py"
# ~/TARGET|REPO_SOURCE
LINKS=(
    ".zprofile|zsh/.zprofile"
    ".zshrc|zsh/.zshrc"
    ".bash_profile|bash/.bash_profile"
    ".bashrc|bash/.bashrc"
    ".inputrc|bash/.inputrc"
    ".config/rex/init.lua|rex/init.lua"
    ".config/nvim|nvim"
    ".config/sesh|sesh"
    ".config/starship.toml|starship/starship.toml"
    ".config/lazygit/config.yml|lazygit/config.yml"
    ".config/ghostty|ghostty"
    ".config/git/config|git/config"
    ".config/direnv/direnv.toml|direnv/direnv.toml"
    ".config/aerospace/aerospace.toml|aerospace/aerospace.toml"
    ".config/borders/bordersrc|borders/bordersrc"
    ".local/bin/mdgen|markdown_generator/mdgen.py"
    ".local/bin/rexssh|rex/rexssh.py"
    ".local/bin/rexclaude|rex/rexclaude.sh"
)
STALE_LINKS=(
    .kitty .config/kitty tmux_connect.sh .local/bin/apps-update .tmux.conf .config/herdr/config.toml
    "Library/Application Support/com.mitchellh.ghostty/config.ghostty"
)
# sesh/sesh.toml imports these; sesh panics (emptying Rex prefix+w) when one is missing
SESH_TOMLS=("$HOME/external/sesh.toml" "$HOME/external/sesh-created.toml")

# ---- shared helpers v1: identical in ~/.dotfiles/setup.sh and every app's setup.sh (setup.sh check compares) ----
ok() { printf '\033[32m  ✔ %s\033[0m\n' "$1"; }
bad() { printf '  \033[31m✘\033[0m %s%s\n' "$1" "${2:+$(printf '  \033[2m→ %s\033[0m' "$2")}"; }
warn() { printf '\033[33m  ! %s\033[0m\n' "$1"; }
dry() { [ "${DRY:-0}" = 1 ]; }
quote() { local c; c="$(printf '%q ' "$@")"; printf '%s' "${c% }"; }
show() { local c; c="$(quote "$@")"; printf '\033[2m  $ %s\033[0m\n' "${c//"$HOME"/\~}" >&2; }
# run CMD...: print the exact command, run it (DRY=1: print only); on failure print it to retry by hand
run() {
    local e
    show "$@"
    dry && return 0
    "$@" && return 0
    e=$?
    printf '\033[31m  ✘ exit %s. Retry by hand:\n    %s\033[0m\n' "$e" "$(quote "$@")" >&2
    return "$e"
}
# try CMD...: like run, but failing is fine (pkill with nothing running, unloading something not loaded)
try() { show "$@"; dry || "$@" >/dev/null 2>&1 || true; }
# ---- end shared helpers ----
hd() { printf '\n\033[1m%s\033[0m\n' "$1"; }
# y/N question; "a" = yes to this and every later one (YES_ALL, also ./setup.sh -y)
ask() {
    local a
    if dry; then printf '%s [plan: yes]\n' "$1"; return 0; fi
    if [ "${YES_ALL:-0}" = 1 ]; then printf '%s [y/N/a] a\n' "$1"; return 0; fi
    read -rp "$1 [y/N/a] " a
    [[ $a == [aA]* ]] && export YES_ALL=1
    [[ $a == [yYaA]* ]]
}
tl() { printf '%s' "${1/#"$HOME"/\~}"; }

# ---- dependencies (DEPS) ----

# intel_only CMD: an x86_64 build on an Apple Silicon Mac (Rosetta: fzf took 1.1 s to start after idle)
intel_only() { [ "$(uname -m)" = arm64 ] && [ "$(lipo -archs "$(command -v "$1")" 2>/dev/null)" = x86_64 ]; }
# starts CMD: brew upgrades can leave these installed but dead (dyld: Library not loaded)
starts() { case $1 in node | chafa) "$1" --version >/dev/null 2>&1 ;; *) true ;; esac; }
# have WHAT: installed, native, and it starts
have() { case $1 in /*) [ -e "$1" ] ;; *) command -v "$1" >/dev/null && ! intel_only "$1" && starts "$1" ;; esac; }
how() { case $1 in -) echo "install by hand" ;; url:*) echo "curl -fsSL ${1#url:} (setup.sh deps)" ;; cask:*) echo "brew install --cask ${1#cask:}" ;; *) echo "brew install $1" ;; esac; }

# prints a line per dependency; fails if any is missing
deps_check() {
    local d w i n=0
    command -v brew >/dev/null || { bad "Homebrew missing" "https://brew.sh"; n=1; }
    for d in "${DEPS[@]}"; do
        IFS='|' read -r w i _ <<<"$d"
        have "$w" && ok "$(tl "$w")" || { bad "$(tl "$w") missing, broken or Intel-only (${d##*|})" "$(how "$i")"; n=$((n + 1)); }
    done
    ((n == 0))
}

# unquarantine PATH: clear macOS Gatekeeper quarantine attribute if present so newly installed binaries/apps aren't blocked
unquarantine() {
    local p="$1"
    [ -e "$p" ] || return 0
    xattr -p com.apple.quarantine "$p" >/dev/null 2>&1 || return 0
    try xattr -dr com.apple.quarantine "$p"
}

# brew-installs every missing dependency (asks first when ASK=1)
deps_fix() {
    local d w i u fs=() cs=() ms=() ws=() us=()
    for d in "${DEPS[@]}"; do
        IFS='|' read -r w i _ <<<"$d"
        have "$w" && continue
        ws+=("$w")
        case $i in -) ms+=("$(tl "$w"): ${d##*|}") ;; url:*) us+=("$w|${i#url:}") ;; cask:*) cs+=("${i#cask:}") ;; *) fs+=("$i") ;; esac
    done
    if ((${#fs[@]} + ${#cs[@]})); then
        if [ "${ASK:-0}" = 1 ] && ! ask "brew install ${fs[*]} ${cs[*]/#/--cask }?"; then return 0; fi
        ((${#cs[@]})) && ! dry && sudo_keepalive
        ((${#fs[@]})) && run brew install "${fs[@]}"
        ((${#cs[@]})) && run brew install --cask "${cs[@]}"
        # strip Gatekeeper quarantine from anything we just installed so macOS doesn't block first launch
        local p
        for w in "${ws[@]}"; do
            case $w in
                /*) unquarantine "$w" ;;
                *)  p="$(command -v "$w" 2>/dev/null || true)"; [ -n "$p" ] && unquarantine "$p" ;;
            esac
        done
    fi
    # url: a single file downloaded to its path (e.g. fzf-git.sh)
    for u in "${us[@]}"; do
        run mkdir -p "$(dirname "${u%%|*}")"
        run curl -fsSL "${u#*|}" -o "${u%%|*}"
    done
    ((${#ms[@]})) && printf '  \033[33m! install by hand: %s\033[0m\n' "${ms[@]}"
    return 0
}

# ---- rule: setup.sh is the only setup script ----

# any other tracked setup/install/update/bootstrap script, Makefile or brew list breaks the rule
rogue_scripts() {
    git -C "$DOT" ls-files | grep -i -E '(^|/)([^/]*(setup|install|update|bootstrap|deps)[^/]*\.(sh|bash|py|txt)|Makefile|Brewfile)$' |
        grep -v -x -E 'setup\.sh'
}

# sudo cache: one password, valid 60 min in every terminal (sudo's default: 5 min, this tab only)
SUDO_CACHE=/etc/sudoers.d/dotfiles
sudo_cache_line() { printf 'Defaults:%s timestamp_timeout=60, timestamp_type=global\n' "$(id -un)"; }
sudo_cache_ok() { [ -e "$SUDO_CACHE" ]; }   # 0440 root: only its existence is visible without sudo
sudo_cache_fix() {
    local t; t="$(mktemp)"
    sudo_cache_line >"$t"
    run /usr/sbin/visudo -cqf "$t" && run sudo /usr/bin/install -m 0440 -o root -g wheel "$t" "$SUDO_CACHE"
    rm -f "$t"
}

# sudo once per run; installs the 60-min global sudo cache (unless disabled) and keeps the timestamp fresh in the background
sudo_keepalive() {
    sudo -v || return 1
    if [ "$(setting sudo_cache)" != false ] && ! sudo_cache_ok; then
        sudo_cache_fix || true
    fi
    [ -n "${SUDO_KEEPALIVE_PID:-}" ] && return 0
    local owner=$$
    ( while kill -0 "$owner" 2>/dev/null; do sudo -n -v 2>/dev/null || exit; sleep 30; done ) &
    SUDO_KEEPALIVE_PID=$!
    export SUDO_KEEPALIVE_PID
    trap 'kill "$SUDO_KEEPALIVE_PID" 2>/dev/null' EXIT
}

# ---- symlinks + ~/external placeholders ----

# link_state TARGET SOURCE: OK | MISSING | WRONG | CONFLICT | BROKEN
link_state() {
    local t=$1 s=$2 rt
    [ -e "$s" ] || { echo BROKEN; return; }
    rt=$(cd "$t" 2>/dev/null && pwd -P)
    if [ -n "$rt" ] && [ "$rt" = "$(cd "$s" 2>/dev/null && pwd -P)" ]; then echo OK
    elif [ -L "$t" ]; then [ "$(readlink "$t")" = "$s" ] && echo OK || echo WRONG
    elif [ -e "$t" ]; then echo CONFLICT
    else echo MISSING; fi
}

# AeroSpace reads ~/.aerospace.toml before ~/.config/aerospace/aerospace.toml, so a stray one wins
shadowed() {
    local f="$HOME/.aerospace.toml"
    { [ -e "$f" ] || [ -L "$f" ]; } && [ "$(readlink "$f" 2>/dev/null)" != "$DOT/aerospace/aerospace.toml" ]
}

# retired links into this repo (broken, or duplicate like Ghostty's App Support link)
stale_links() {
    local l
    for l in "${STALE_LINKS[@]}"; do
        l="$HOME/$l"
        [ -L "$l" ] && [[ $(readlink "$l") == "$DOT"/* ]] && echo "$l"
    done
}

# prints each problem `fix` repairs; fails if there is any
links_check() {
    local l t s n=0
    for l in "${LINKS[@]}"; do
        t="$HOME/${l%%|*}" s="$DOT/${l#*|}"
        case $(link_state "$t" "$s") in
            OK) continue ;;
            MISSING) bad "$(tl "$t") missing (-> $(tl "$s"))" ;;
            WRONG) bad "$(tl "$t") points to $(readlink "$t"), expected $(tl "$s")" ;;
            CONFLICT) bad "$(tl "$t") is a real file/dir in the way" ;;
            BROKEN) bad "$(tl "$t"): source missing $(tl "$s")" ;;
        esac
        n=$((n + 1))
    done
    while IFS= read -r t; do bad "$(tl "$t") stale link -> $(readlink "$t")"; n=$((n + 1)); done < <(stale_links)
    for t in "${SESH_TOMLS[@]}"; do
        [ -e "$t" ] || { bad "$(tl "$t") missing (sesh crashes)"; n=$((n + 1)); }
    done
    shadowed && { bad "~/.aerospace.toml shadows our aerospace config"; n=$((n + 1)); }
    [ -e "$HOME/.hushlogin" ] || { bad "~/.hushlogin missing (every new pane prints 'Last login: …')"; n=$((n + 1)); }
    ((n == 0))
}

# ~/.gitconfig used to link into this repo; make it a machine-local file with the same identity, minus aliases
gitconfig_migrate() {
    local f="$HOME/.gitconfig" tmp
    [ -L "$f" ] && [[ $(readlink "$f") == "$DOT"/* ]] || return 0
    tmp="$(mktemp)"
    if ! cp -L "$f" "$tmp" 2>/dev/null; then
        rm -f "$tmp"
        warn "~/.gitconfig links to a missing file; leaving it (set identity: git config --global user.name/email)"
        return 0
    fi
    run rm "$f" && run mv "$tmp" "$f"
    try git config -f "$f" --remove-section alias
    try git config -f "$f" --remove-section filter.lfs
    warn "~/.gitconfig is now a machine-local file (was a link into the repo); check user.name/email"
}

# repairs everything links_check reports; anything in the way is moved to $BACKUP_PREFIX-<time>
links_fix() {
    local l t s rel backup
    backup="$BACKUP_PREFIX-$(date +%s)"
    for l in "${LINKS[@]}"; do
        t="$HOME/${l%%|*}" s="$DOT/${l#*|}"
        case $(link_state "$t" "$s") in
            OK) continue ;;
            BROKEN) warn "skip (source missing): $(tl "$s")"; continue ;;
        esac
        [ -L "$t" ] && run rm "$t"
        if [ -e "$t" ]; then   # something real in the way: keep it under $backup
            rel="${t#"$HOME"/}"
            run mkdir -p "$backup/$(dirname "$rel")"
            run mv "$t" "$backup/$rel"
        fi
        run mkdir -p "$(dirname "$t")"
        run ln -s "$s" "$t"
    done
    while IFS= read -r t; do run rm "$t"; done < <(stale_links)
    # empty sesh import targets; never touch an existing file or link (~/src/home_server links its own sessions here)
    for t in "${SESH_TOMLS[@]}"; do
        [ -e "$t" ] || [ -L "$t" ] && continue
        run mkdir -p "${t%/*}"
        run touch "$t"
    done
    if shadowed; then
        run mkdir -p "$backup" && run mv "$HOME/.aerospace.toml" "$backup/"
    fi
    gitconfig_migrate
    [ -e "$HOME/.hushlogin" ] || run touch "$HOME/.hushlogin"   # login(1) then skips "Last login: …"
    dry || { links_check >/dev/null && ok "all ${#LINKS[@]} symlinks OK"; }
}

# ---- repos: every clone at ~/src/<repo> ----

# ✘ for a git repo in ~ or ~/.config (old homes) and for a ~/external/twigly.toml path that is gone
repos_check() {
    local d p n=0
    for d in "$HOME"/* "$HOME"/.config/*; do
        [ -e "$d/.git" ] || continue
        bad "repo outside ~/src: $(tl "$d")" "mv $(tl "$d") ~/src/$(basename "$d")  (then fix paths: rg $(tl "$d"))"
        n=$((n + 1))
    done
    while IFS= read -r p; do
        [ -d "${p/#\~/$HOME}" ] || { bad "~/external/twigly.toml: $p does not exist" "fix the path in Twigly.app"; n=$((n + 1)); }
    done < <(sed -n 's/^path = "\(.*\)"/\1/p' "$HOME/external/twigly.toml" 2>/dev/null)
    ((n)) || ok "$(find "$HOME/src" -mindepth 2 -maxdepth 2 -name .git | wc -l | tr -d ' ') repos in ~/src, none left in ~ or ~/.config"
}

# ---- settings: ~/external/dotfiles.toml (this Mac's choices, never in the repo) ----

SETTINGS="$HOME/external/dotfiles.toml"
SETTING_KEYS="worktree_on_create sudo_cache new-session-default rex_tabs"
LEGACY_WT='^[[:space:]]*(export[[:space:]]+)?WORKTREE_ON_CREATE='
# setting KEY: its value (quotes + trailing comment stripped); empty when unset
setting() {
    { sed -nE "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*//p" "$SETTINGS" 2>/dev/null || true; } | tail -1 |
        sed -E 's/[[:space:]]*#.*$//; s/^"(.*)"$/\1/'
}
legacy_wt_files() { local f; for f in "$HOME/external/.bash_profile" "$HOME/external/.bashrc" "$HOME/external/.zprofile" "$HOME/external/.zshrc"; do grep -qsE "$LEGACY_WT" "$f" && echo "$f"; done; return 0; }

settings_check() {
    local k n=0
    [ -f "$SETTINGS" ] || { bad "~/external/dotfiles.toml missing (this Mac's settings)" "$DOT/setup.sh fix"; return 1; }
    ok "~/external/dotfiles.toml: worktree_on_create=$(setting worktree_on_create) sudo_cache=$(setting sudo_cache) rex_tabs=$(rex_tabs)"
    while IFS= read -r k; do
        [[ " $SETTING_KEYS " == *" $k "* ]] || { bad "~/external/dotfiles.toml: unknown key $k" "keys: $SETTING_KEYS"; n=1; }
    done < <(sed -nE 's/^[[:space:]]*([a-z_-]+)[[:space:]]*=.*/\1/p' "$SETTINGS")
    for k in $(legacy_wt_files); do bad "$(tl "$k"): old WORKTREE_ON_CREATE export (now worktree_on_create in dotfiles.toml)" "$DOT/setup.sh fix"; n=1; done
    return "$n"
}

# create dotfiles.toml from the template; an old WORKTREE_ON_CREATE=true export becomes worktree_on_create = true
settings_fix() {
    local f v
    [ -f "$SETTINGS" ] || run cp "$DOT/dotfiles.example.toml" "$SETTINGS"
    for f in $(legacy_wt_files); do
        v="$(sed -nE "s/$LEGACY_WT//p" "$f" | tail -1 | tr -d "\"'")"
        [ "$v" = true ] && run "$DOT/bash/worktree.sh" --set true
        run sed -i '' -E "/$LEGACY_WT/d" "$f"
    done
}

# set KEY VALUE in dotfiles.toml
setting_set() { run sed -i '' -E "s/^$1[[:space:]]*=.*/$1 = $2/" "$SETTINGS"; }

# ---- pictures in the terminal (bash/preview.sh, bash/pictures.sh) ----

# term_draws: asks this terminal whether it draws kitty pictures (needs a real terminal; the "c" reply ends the wait)
term_draws() {
    local old reply
    old=$(stty -g </dev/tty) || return 1
    stty -echo -icanon </dev/tty
    printf '\033_Gi=31,s=1,v=1,a=q,t=d,f=24;AAAA\033\\\033[c' >/dev/tty
    IFS= read -r -t 2 -d c reply </dev/tty
    stty "$old" </dev/tty
    [[ $reply == *"i=31;OK"* ]]
}

# draws a real picture the way cat and fzf do, and looks at what comes out
pictures_check() {
    local n=0 sh pic="$DOT/nvim/images/nikko-toshogu.jpg" pv="$DOT/bash/preview.sh"
    TERM_PROGRAM=rex "$pv" --pic "$pic" 2>/dev/null | LC_ALL=C grep -a '_Ga=T,' >/dev/null &&
        ok "preview.sh draws a picture" || { bad "preview.sh draws nothing" "$pv $pic"; n=1; }
    TERM_PROGRAM=rex FZF_PREVIEW_COLUMNS=40 FZF_PREVIEW_LINES=20 "$pv" --pic "$pic" 2>/dev/null | LC_ALL=C grep -a '_Ga=T,U=1,' >/dev/null &&
        ok "fzf preview draws a picture" || { bad "fzf preview draws nothing" "FZF_PREVIEW_COLUMNS=40 FZF_PREVIEW_LINES=20 $pv $pic"; n=1; }
    for sh in zsh bash; do
        "$sh" -ic 'typeset -f _pic_or cat bat' 2>/dev/null </dev/null | grep -c '_pic_or bat' >/dev/null &&
            ok "$sh: cat / bat show pictures" || { bad "$sh: cat / bat do not show pictures (bash/pictures.sh not loaded)" "$DOT/setup.sh fix"; n=1; }
    done
    if [ -t 0 ] && [ -t 1 ]; then
        term_draws && ok "this terminal draws pictures (${TERM_PROGRAM:-$TERM})" || warn "this terminal (${TERM_PROGRAM:-$TERM}) cannot draw pictures: use Rex or Ghostty"
    fi
    return $n
}

# ---- check: read-only, prints the fix for each ✘ ----

# worktree_on_create, base, Twigly script exactly as bash/worktree.sh reads them (shell env ignored)
wt_settings() { env -u WORKTREE_ON_CREATE -u WORKTREE_BASE -u TWIGLY_SCRIPT "$DOT/bash/worktree.sh" --settings; }

check() {
    local t on base twigly n tt="$HOME/external/twigly.toml" log="$HOME/Library/Logs/dotfiles/worktree.log"
    { read -r on; read -r base; read -r twigly; } < <(wt_settings)
    hd "Dependencies (DEPS in setup.sh)"
    deps_check || bad "missing dependencies" "$DOT/setup.sh deps"
    local fg l; fg="$(font_gaps)"
    [ -z "$fg" ] && ok "terminal fonts load and have Nerd Font icons (Rex, Ghostty)" || while IFS= read -r l; do bad "$l"; done <<<"$fg"
    python3 "$MDGEN" node-check 2>/dev/null && ok "mdgen node helpers (npm install)" || bad "mdgen node helpers not installed (mermaid, math, email)" "$DOT/setup.sh node"
    [ -x "$twigly" ] && ok "Twigly script  $(tl "$twigly")" || bad "Twigly script missing: $twigly" "$DOT/setup.sh apps twigly"

    hd "Pictures in the terminal (cat x.png, fzf previews)"
    pictures_check

    hd "Settings (~/external/dotfiles.toml)"
    settings_check
    if [ "$(setting sudo_cache)" = false ]; then ok "sudo cache off (sudo_cache = false)"
    elif sudo_cache_ok; then ok "sudo password cached 60 min, all terminals ($SUDO_CACHE)"
    else bad "sudo asks again every 5 min and in every tab (sudo_cache = true)" "$DOT/setup.sh sudo-cache"; fi
    local sh; sh="$(login_shell)"
    [[ "$sh" == */zsh ]] && ok "login shell is $sh" || bad "login shell is ${sh:-unknown} (not /bin/zsh)" "zsh -l (test)  then  chsh -s /bin/zsh"
    if history_needs_import; then
        bad "~/.bash_history not yet merged into ~/.zsh_history" "$DOT/setup.sh fix"
    else
        ok "~/.zsh_history ready ($(wc -l < "$HOME/.zsh_history" 2>/dev/null | tr -d ' ' || echo 0) lines)"
    fi

    hd "Repos (~/src/<repo>, CONVENTIONS.md)"
    repos_check

    hd "Apps (each app's own setup.sh check)"
    apps_check

    hd "Configs + logs (configs.toml)"
    configs_check && ok "every config and log is listed: $DOT/setup.sh configs"

    hd "One setup script"
    local rogue; rogue=$(rogue_scripts)
    [ -z "$rogue" ] && ok "setup.sh is the only setup/install script" || bad "other setup scripts (fold into setup.sh): $(echo $rogue)"

    hd "Symlinks + ~/external sesh tomls"
    links_check && ok "all ${#LINKS[@]} symlinks, ~/external/sesh.toml, ~/external/sesh-created.toml OK" ||
        bad "needs fixing" "$DOT/setup.sh fix"

    hd "Rex (~/.config/rex/init.lua)"
    rex_check || bad "Rex needs fixing" "$DOT/setup.sh  (item rex)"

    hd "What opens code files (Nvim.app, rex/open-file.sh)"
    local o; o="$(st_openers)"; [[ $o == ok* ]] && ok "${o#*|}" || bad "${o#*|}" "$DOT/setup.sh  (item openers)"

    hd "Worktree on new space"
    if [ -f "$tt" ]; then
        n=$(grep -c '^\[\[repos\]\]' "$tt")
        ((n > 0)) && ok "~/external/twigly.toml  $n repos: $(sed -n 's/^name = "\(.*\)"/\1/p' "$tt" | paste -sd' ' -)" ||
            bad "~/external/twigly.toml has no [[repos]]" "add repos in the Twigly app"
    else
        bad "~/external/twigly.toml missing (worktree repo list)" "open Twigly.app once, add repos"
    fi
    if [[ $on == true ]]; then ok "worktree_on_create = true  (prefix+n makes worktrees in $(tl "$base"))"
    elif [[ -z $on ]]; then ok "worktree_on_create not set  (prefix+n asks y/n on the first new name and saves it)"
    else ok "worktree_on_create = $on  (prefix+n makes a plain folder; palette: New Session Worktrees On/Off)"; fi
    grep -q '"ctrl+b>n", "new_session"' "$DOT/rex/init.lua" && ok "prefix+n bound in rex/init.lua" || bad "prefix+n not bound" "check rex/init.lua"

    if [ -f "$log" ]; then
        hd "Last worktree run ($(tl "$log"))"
        awk '/ ---- /{b=""} {b=b "  " $0 "\n"} END{printf "%s", b}' "$log"
    fi

    hd "How prefix+n makes worktrees"
    cat <<EOF
  prefix+n                        rex/init.lua new_session: popup (pick.sh --newprompt): readline keys, suggestions, empty ⏎ = ~/jira/<date>
  worktree_on_create unset        asks y/n once, saved (palette "New Session Worktrees On/Off" flips it)
  pick repos (all ticked)         list from ~/external/twigly.toml
  bash/worktree.sh NAME REPOS     Twigly twigly-wt.sh create -> $(tl "$base")/NAME/<repo>, branch NAME
  Rex session NAME opens there    saved to ~/external/sesh-created.toml (prefix+w lists it)
EOF
}

# ---- items: one status + one fix each; the menu, install and plan all use these ----
# st_NAME prints "ok|detail" or "bad|detail" (quiet, read-only); fix_NAME makes it so (DRY=1: prints the commands)
ITEMS="sudo deps node links settings shell tickets rex herdr bansho twigly dbVoiceAnywhere lens dbDB macos openers"

st_deps() {
    local d w m=()
    for d in "${DEPS[@]}"; do w="${d%%|*}"; have "$w" || m+=("$(basename "$w")"); done
    local fg; fg="$(font_gaps)"; [ -n "$fg" ] && m+=("Nerd Font icons ($(head -1 <<<"$fg" | cut -d' ' -f1))")
    ((${#m[@]})) && echo "bad|missing: ${m[*]}" || echo "ok|${#DEPS[@]} tools (DEPS), Nerd Font icons"
}
fix_deps() { deps_fix; }
st_node() { python3 "$MDGEN" node-check >/dev/null 2>&1 && echo "ok|mdgen node helpers" || echo "bad|mdgen node helpers not installed"; }
fix_node() { python3 "$MDGEN" node-check >/dev/null 2>&1 || run python3 "$MDGEN" node; }
st_links() { links_check >/dev/null 2>&1 && echo "ok|${#LINKS[@]} symlinks + sesh tomls" || echo "bad|$(links_check 2>&1 | grep -c '✘') to fix"; }
fix_links() { links_fix; }
st_settings() { settings_check >/dev/null 2>&1 && echo "ok|worktree_on_create=$(setting worktree_on_create) sudo_cache=$(setting sudo_cache) rex_tabs=$(rex_tabs)" || echo "bad|dotfiles.toml missing or has an old/unknown key"; }
fix_settings() { settings_fix; }
login_shell() { dscl . -read "/Users/${USER:-$(id -un)}" UserShell 2>/dev/null | awk '{print $2}'; }
HIST_STAMP="$HOME/.local/state/dotfiles/bash-history-migrated"
history_needs_import() {
    [ ! -f "$HIST_STAMP" ] && [ -s "$HOME/.bash_history" ] || return 1
    local bl zl
    bl=$(wc -l < "$HOME/.bash_history" 2>/dev/null | tr -d ' ')
    zl=$(wc -l < "$HOME/.zsh_history" 2>/dev/null | tr -d ' ' || echo 0)
    [ "${zl:-0}" -lt "${bl:-0}" ]
}
history_import() {
    history_needs_import || return 0
    if dry; then
        printf '\033[2m  $ merge ~/.bash_history -> ~/.zsh_history (one-time)\033[0m\n' >&2
        return 0
    fi
    python3 - "$HOME/.bash_history" "$HOME/.zsh_history" "$HIST_STAMP" <<'PY'
import os, re, sys, time
bh, zh, stamp = sys.argv[1:4]
now = int(time.time())
entries = []
ts = now
with open(bh, "rb") as f:
    for raw in f:
        line = raw.decode("utf-8", "surrogateescape").rstrip("\r\n")
        if not line:
            continue
        if re.fullmatch(r"#\d{9,11}", line):
            ts = int(line[1:])
            continue
        if entries and entries[-1][1] == line:
            continue
        entries.append((ts, line))
existing = b""
if os.path.exists(zh):
    with open(zh, "rb") as f:
        existing = f.read()
tmp = zh + ".tmp"
with open(tmp, "wb") as out:
    for t, cmd in entries:
        out.write(f": {t}:0;{cmd}\n".encode("utf-8", "surrogateescape"))
    if existing:
        out.write(existing)
os.chmod(tmp, 0o600)
os.replace(tmp, zh)
os.makedirs(os.path.dirname(stamp), exist_ok=True)
open(stamp, "w").close()
print(f"merged {len(entries)} entries from ~/.bash_history into ~/.zsh_history")
PY
    ok "merged ~/.bash_history into ~/.zsh_history"
}
st_shell() {
    local sh; sh="$(login_shell)"
    if [[ "$sh" != */zsh ]]; then echo "bad|login shell is ${sh:-unknown} (not /bin/zsh)"
    elif history_needs_import; then echo "bad|~/.bash_history not yet merged into ~/.zsh_history"
    elif atuin_needs_import; then echo "bad|atuin has not imported ~/.zsh_history (Ctrl-R would start empty)"
    else echo "ok|$sh + zsh_history + atuin"; fi
}
ATUIN_STAMP="$HOME/.local/state/dotfiles/atuin-imported"
atuin_needs_import() { command -v atuin >/dev/null && [ ! -f "$ATUIN_STAMP" ]; }
# one-time: pull ~/.zsh_history into atuin's database
atuin_import() {
    atuin_needs_import || return 0
    run atuin import auto
    dry || { mkdir -p "${ATUIN_STAMP%/*}" && touch "$ATUIN_STAMP"; }
}
# ticket folders (~/jira/<TICKET>) without the direnv .envrc that worktree.sh writes
tickets_missing() { local d; for d in "$HOME"/jira/*/; do [ -d "$d" ] && [ ! -e "${d}.envrc" ] && echo "${d%/}"; done; }
st_tickets() {
    local n; n=$(tickets_missing | wc -l | tr -d ' ')
    command -v direnv >/dev/null || { echo "bad|direnv missing (deps)"; return; }
    ((n == 0)) && echo "ok|every ~/jira/<TICKET> has an .envrc (direnv: \$TICKET, \$JIRA_TICKET_URL)" || echo "bad|$n ~/jira folders without .envrc"
}
fix_tickets() { local d; while read -r d; do [ -n "$d" ] && run "$DOT/bash/worktree.sh" --envrc "$d"; done < <(tickets_missing); return 0; }
fix_shell() {
    local sh; sh="$(login_shell)"
    if [[ "$sh" != */zsh ]]; then
        grep -qx /bin/zsh /etc/shells 2>/dev/null || run sudo sh -c 'echo /bin/zsh >> /etc/shells'
        run chsh -s /bin/zsh
    fi
    history_import
    atuin_import
}
# rex: the app settings our Ghostty/herdr config had, Remote Control (prefix+w/n/a/s switch sessions),
# ~/external/rex/ssh-hosts.toml (rexssh hosts), and Claude's statusLine = rex/claude-status.sh (tokens + plan limits on the tab).
# Each setting: stored key | stored value | app action that sets it | its value (applied with `rex do`; Rex not running: defaults write)
REX_DOMAIN=com.superlogical.rex
# Rex tab layout saved by prefix+b: top (numbered tabs above the panes) or left (tab sidebar); usage: rex_tabs
rex_tabs() { [ "$(setting rex_tabs)" = left ] && echo left || echo top; }
REX_TAB_STYLE="Workspace.tabStyle|horizontal|client.setting.interface.toolbar.layout|above"
if [ "$(rex_tabs)" = left ]; then REX_TAB_STYLE="Workspace.tabStyle|vertical|client.setting.interface.toolbar.layout|left"; fi
REX_SETTINGS=(
    "Workspace.appearance|dark|-|dark"
    "rex.client.remoteControl|1|-|true"
    "$REX_TAB_STYLE"
    "Workspace.toolbarBehavior|alwaysShow|client.setting.interface.toolbar.auto_hide_toolbar|always_show"
    "Workspace.interfaceStyle|blendTheme|client.setting.interface.appearance.tint|true"   # blendTheme = glass + theme tint: needs both actions
    "Workspace.interfaceStyle|blendTheme|client.setting.interface.appearance.style|glass"
    "Workspace.showsActivePaneBorder|1|client.setting.interface.active_panes.active_border|true"
    "Workspace.activePaneBorderColor|blue|client.setting.interface.active_panes.active_border_color|blue"
    "Workspace.activePaneBorderOpacity|1|client.setting.interface.active_panes.active_border_opacity|100"
    "Workspace.darkUsesExtendedThemePalette|1|client.setting.themes.dark.extended_palette|true"
    "Workspace.paneHeaderVisibility|never|client.setting.interface.panes.headers|hidden"
    "Workspace.tabIconCount|0|client.setting.interface.tabs.count|0"
    "Workspace.tabsFillAvailableSpace|0|client.setting.interface.tab_behavior.fill|false"
    "Workspace.animationStyle|off|client.setting.interface.animation.style|off"
    "Workspace.terminalFontName|Hack Nerd Font|client.setting.terminal.typography.font|Hack Nerd Font"
    "Workspace.terminalOptionKeyBehavior|actsAsAlt|client.setting.terminal.keyboard.option|sends_alt"
    "Workspace.terminalCopyOnSelect|1|client.setting.terminal.selection.copy_on_select|true"
    "Workspace.terminalUsesDisplayP3|1|client.setting.terminal.colors.display_p3|true"
    "Workspace.inactivePaneContentOpacity|0.85|client.setting.interface.inactive_panes.content_opacity|85"
    "Workspace.playsProgramActivitySounds|0|client.setting.notifications.activity.sounds|false"
    "Workspace.showsProgramActivityNotifications|1|client.setting.notifications.activity.system_notifications|true"
    "Workspace.terminalPaddingX|3|client.setting.interface.pane_padding.horizontal|3"   # room for the active border; same number as PANE_PAD in rex/init.lua
    "Workspace.terminalPaddingY|3|client.setting.interface.pane_padding.vertical|3"
    "Workspace.quickTerminalPin|top|-|top"
    "Workspace.quickTerminalPinWidthPercent|100|-|100"
    "Workspace.quickTerminalPinHeightPercent|40|-|40"
)
REX_THEME="$DOT/rex/themes/tokyonight-night"
REX_SSH_HOSTS="$HOME/external/rex/ssh-hosts.toml"
STATUSLINE_CMD='$HOME/.dotfiles/rex/claude-status.sh'
statusline_ok() { ! command -v claude >/dev/null || [ "$(jq -r '.statusLine.command // ""' "$HOME/.claude/settings.json" 2>/dev/null)" = "$STATUSLINE_CMD" ]; }
# Claude Code mod: a Rex pane per running subagent (turned off by hand in /plugin still counts as set up)
PANES_MOD=subagent-panes@claude-subagent-panes
panes_ok() { ! command -v claude >/dev/null || jq -e --arg m "$PANES_MOD" '.enabledPlugins | has($m)' "$HOME/.claude/settings.json" >/dev/null 2>&1; }
# prints selected | imported ID | missing for the theme file's name; usage: rex_theme_state
rex_theme_state() {
    defaults export "$REX_DOMAIN" - 2>/dev/null | python3 -I -c 'import json,plistlib,sys
try: d=plistlib.loads(sys.stdin.buffer.read()); t=json.loads(d.get("Workspace.customThemes",b"[]"))
except Exception: d,t={},[]
ids=[x.get("id") for x in t if x.get("name")==sys.argv[1]]
print("selected" if d.get("Workspace.darkThemeID") in ids else "imported "+ids[-1] if ids else "missing")' "${REX_THEME##*/}"
}
# import the theme if missing, select it if not selected; usage: ./setup.sh theme
rex_theme_fix() {
    local st
    # Rex only shows the dark theme while its own appearance is dark
    if [ "$(defaults read "$REX_DOMAIN" Workspace.appearance 2>/dev/null)" != dark ]; then
        run defaults write "$REX_DOMAIN" Workspace.appearance -string dark
        warn "Rex set to dark: quit and reopen Rex to see it"
    fi
    st="$(rex_theme_state)"
    if [ "$st" = missing ]; then run rex do client.theme.import path="$REX_THEME"; dry || sleep 1; st="$(rex_theme_state)"; fi
    case $st in "imported "*)
        run defaults write "$REX_DOMAIN" Workspace.darkThemeID -string "${st#imported }"; dry || sleep 1
        warn "theme selected: quit and reopen Rex to see it" ;;
    esac
    dry || [ "$(rex_theme_state)" != missing ] || warn "theme not imported: open Rex, then rerun $DOT/setup.sh theme"
}
# everything needed to debug the theme, printed and copied to the clipboard
theme_cmd() {
    echo "repo: $(git -C "$DOT" log --oneline -1)"
    echo "before: $(rex_theme_state)"
    rex_theme_fix
    echo "after: $(rex_theme_state)"
    echo "Rex appearance: $(defaults read "$REX_DOMAIN" Workspace.appearance 2>/dev/null || echo unset)"
}
# Nerd Font: every terminal's font must be one macOS can load AND hold the icon glyphs (else prompts/eza/lazygit show ? or boxes)
# usage: font_state "Hack Nerd Font"  ->  ok | missing | no-glyphs   (powerline , folder , git , tux )
font_state() {
    osascript -l JavaScript -e 'ObjC.import("AppKit"); function run(a){var f=$.NSFont.fontWithNameSize(a[0],12); if(f.isNil()) return "missing";
var cs=f.coveredCharacterSet, m=[0xE0A0,0xF07B,0xE725,0xF17C].filter(function(c){return !cs.longCharacterIsMember(c)}); return m.length?"no-glyphs":"ok"}' "$1" 2>/dev/null || echo missing
}
# usage: font_gaps  ->  one "app: font problem" per line, nothing when every terminal font is fine
font_gaps() {
    local app fam st
    while IFS='|' read -r app fam; do
        [ -n "$fam" ] || continue
        st="$(font_state "$fam")"
        case $st in
            ok) ;;
            missing) echo "$app font \"$fam\" not installed or not loaded (brew reinstall --cask font-hack-nerd-font, then quit + reopen $app)" ;;
            *) echo "$app font \"$fam\" has no Nerd Font icons (use \"Hack Nerd Font\")" ;;
        esac
    done < <(
        [ -e /Applications/Rex.app ] && echo "Rex|$(defaults read "$REX_DOMAIN" Workspace.terminalFontName 2>/dev/null)"
        [ -e /Applications/Ghostty.app ] && echo "Ghostty|$(sed -n 's/^font-family *= *"\{0,1\}\([^"]*\)"\{0,1\} *$/\1/p' "$DOT/ghostty/config.ghostty" | head -1)"
    )
    return 0
}
rex_gaps() {
    local g=() l key want
    [ -e /Applications/Rex.app ] || { echo "Rex.app not installed"; return; }
    for l in "${REX_SETTINGS[@]}"; do
        IFS='|' read -r key want _ _ <<<"$l"
        [ "$(defaults read "$REX_DOMAIN" "$key" 2>/dev/null)" = "$want" ] || g+=("${key#*.} not $want")
    done
    [ "$(rex_theme_state)" = selected ] || g+=("theme ${REX_THEME##*/} not selected")
    [ -f "$REX_SSH_HOSTS" ] || g+=("$(tl "$REX_SSH_HOSTS") missing")
    statusline_ok || g+=("Claude statusLine is not rex/claude-status.sh")
    panes_ok || g+=("Claude mod subagent-panes not installed")
    (IFS=','; echo "${g[*]}")
}
rex_check() {
    local g; g="$(rex_gaps)"
    [ -z "$g" ] && { ok "Rex: ${#REX_SETTINGS[@]} settings (tabs $(rex_tabs), Remote Control …), theme, ssh-hosts.toml"; return 0; }
    bad "Rex: $g" "$DOT/setup.sh  (item rex)"; return 1
}
st_rex() { local g; g="$(rex_gaps)"; [ -z "$g" ] && echo "ok|${#REX_SETTINGS[@]} settings, theme, ssh hosts file" || echo "bad|$g"; }
fix_rex() {
    local l key want action value t
    [ -e /Applications/Rex.app ] || { warn "install Rex.app by hand: https://www.superlogical.com/rex"; return 0; }
    for l in "${REX_SETTINGS[@]}"; do
        IFS='|' read -r key want action value <<<"$l"
        [ "$(defaults read "$REX_DOMAIN" "$key" 2>/dev/null)" = "$want" ] && continue
        # the running app applies it at once; without it (or for Remote Control itself) the stored value, read at launch
        if [ "$action" != - ] && rex do "$action" value="$value" >/dev/null 2>&1; then show rex do "$action" value="$value"; continue; fi
        case $want in 0|1) t=-bool; [ "$want" = 1 ] && want=true || want=false ;; *[!0-9.]*) t=-string ;; *) t=-float ;; esac
        case $key in *.terminalPadding?) t=-float want=$value ;; esac   # 0 is a size here, not false
        run defaults write "$REX_DOMAIN" "$key" "$t" "$want"
    done
    rex_theme_fix
    if [ ! -f "$REX_SSH_HOSTS" ]; then run mkdir -p "${REX_SSH_HOSTS%/*}" && run cp "$DOT/rex/ssh-hosts.example.toml" "$REX_SSH_HOSTS"; fi
    statusline_ok || { run mkdir -p "$HOME/.claude"
        run python3 -c 'import json,os,sys; p,c=sys.argv[1],sys.argv[2]; d=json.load(open(p)) if os.path.exists(p) else {}; d["statusLine"]={"type":"command","command":c}; open(p+".tmp","w").write(json.dumps(d,indent=2)+"\n"); os.replace(p+".tmp",p)' "$HOME/.claude/settings.json" "$STATUSLINE_CMD"; }
    panes_ok || run claude plugin install "${PANES_MOD%@*}" --marketplace neelrocketbots/claude-subagent-panes --config detail=full
    return 0
}
# herdr is retired (Rex replaced it): leftovers on this Mac, removed only after the menu's question.
# Lens still calls herdr for "SSH to server…" and its warm Grammar agent (falls back to claude -p) until it moves to Rex.
HERDR_LEFTOVERS=("/Applications/Herdr.app" "$HOME/.local/bin/herdr" "$HOME/.config/herdr" "$HOME/.local/state/herdr")
herdr_left() { local f; for f in "${HERDR_LEFTOVERS[@]}"; do [ -e "$f" ] && echo "$f"; done; return 0; }
st_herdr() { local l; l="$(herdr_left | wc -l | tr -d ' ')"; ((l)) && echo "bad|$l herdr leftovers (retired; Lens SSH spaces still use it)" || echo "ok|retired, nothing left"; }
fix_herdr() {
    local f
    try pkill -x herdr
    while IFS= read -r f; do [ -n "$f" ] && run rm -rf "$f"; done < <(herdr_left)
    return 0
}
# latest_tag owner/repo: the newest release tag (rN-sha), empty when offline
# gh_ok: gh is installed and logged in (then releases come through gh: private repos work, no API rate limit)
gh_ok() { command -v gh >/dev/null 2>&1 && gh auth token >/dev/null 2>&1; }
latest_tag() {
    local t
    if gh_ok; then t="$(gh api "repos/$1/releases/latest" -q .tag_name 2>/dev/null)" && printf '%s\n' "$t"; return 0; fi
    { curl -fsSL -m 5 "https://api.github.com/repos/$1/releases/latest" 2>/dev/null || true; } | sed -n 's/.*"tag_name": *"\([^"]*\)".*/\1/p' | head -1
}
st_app() {
    local app dst h v tag repo; repo="$(grep "^$1|" <<<"$APPS" | cut -d'|' -f2)"; app="$(grep "^$1|" <<<"$APPS" | cut -d'|' -f4)"
    dst="/Applications/$app.app"; h="$dst/Contents/Resources/setup.sh"
    [ -e "$dst" ] || { echo "bad|not installed"; return; }
    v="$(plist_v "$dst")"; tag="$(latest_tag "$repo")"
    # version 1.0.N and tag rN-sha share N (commit count): older install = update available
    local n=""; [[ $tag =~ ^r([0-9]+)- ]] && n="${BASH_REMATCH[1]}"
    if [ -n "$n" ] && [[ ${v##*.} =~ ^[0-9]+$ ]] && ((${v##*.} < n)); then echo "bad|$v installed, $tag released"; return; fi
    [ -x "$h" ] || { echo "bad|$v: older build without its own setup.sh"; return; }
    "$h" check >/dev/null 2>&1 && echo "ok|$v${tag:+ (latest $tag)}" || echo "bad|$v: its check fails (./setup.sh check)"
}
st_bansho() { st_app bansho; }
st_twigly() { st_app twigly; }
st_dbVoiceAnywhere() { st_app dbVoiceAnywhere; }
st_lens() { st_app lens; }
st_dbDB() { st_app dbDB; }
fix_bansho() { apps bansho; }
fix_twigly() { apps twigly; }
fix_dbVoiceAnywhere() { apps dbVoiceAnywhere; }
fix_lens() { apps lens; }
fix_dbDB() { apps dbDB; }
st_sudo() {
    [ "$(setting sudo_cache)" = false ] && { echo "ok|off (sudo_cache = false)"; return; }
    sudo_cache_ok && echo "ok|one password, 60 min, every terminal" || echo "bad|sudo asks every 5 min in every tab"
}
fix_sudo() { [ "$(setting sudo_cache)" = false ] || sudo_cache_ok || sudo_cache_fix; }
macos_gaps() {
    local g=()
    [ "$(defaults read com.apple.controlcenter AutoHideMenuBarOption 2>/dev/null)" = 3 ] || g+=("menu bar hides")
    [ "$(defaults read com.apple.spaces spans-displays 2>/dev/null)" = 1 ] || g+=("separate Spaces per display")
    [ -L /usr/local/bin/ghostty ] || g+=("no ghostty CLI link")
    [[ "$(uname -m)" != arm64 ]] || pgrep -q oahd || g+=("no Rosetta")
    echo "${g[*]}"
}
st_macos() { local g; g="$(macos_gaps)"; [ -z "$g" ] && echo "ok|menu bar, Spaces, ghostty CLI, Rosetta" || echo "bad|$g"; }
fix_macos() {
    [ -L /usr/local/bin/ghostty ] || run sudo ln -sf /Applications/Ghostty.app/Contents/MacOS/ghostty /usr/local/bin/ghostty
    # Rosetta 2 for Intel-only apps on Apple silicon (oahd is its daemon)
    [[ "$(uname -m)" != arm64 ]] || pgrep -q oahd || run sudo softwareupdate --install-rosetta --agree-to-license
    # menu bar never auto-hides (macOS 26+: AutoHideMenuBarOption 3 = Never overrides _HIHideMenuBar)
    run defaults write NSGlobalDomain _HIHideMenuBar -bool false
    run defaults write com.apple.controlcenter AutoHideMenuBarOption -int 3
    run osascript -e 'tell application "System Events" to set autohide menu bar of dock preferences to false'
    try killall ControlCenter Finder
    # "Displays have separate Spaces" off (needs logout/login)
    run defaults write com.apple.spaces spans-displays -bool true
}
# ---- what opens text/code files on a double-click: Nvim.app -> rex/open-file.sh -> nvim in a Rex tab (never VS Code) ----
# For an agent setting up another Mac (work): a double-clicked file must ALWAYS open in one session named "open files", and
# that session + the new tab must be shown and the terminal brought to the front, so the file is never lost in some other session.
# On Rex, rex/open-file.sh already does it (nothing to write, just `./setup.sh`, item openers). On another terminal, do the same steps:
#   rex new "open files" --window a.toml -- nvim a.toml                            1. session missing: make it, the file is its first tab
#   rex window new -s SESSION_ID a.toml -- nvim a.toml                             2. session there: add a tab
#   rex -C CLIENT_ID do session.select session_id=SESSION_ID window_id=WINDOW_ID   3. show it (ids: `--json` on 1/2, `rex client ls --json`)
#   open -a Rex                                                                    4. terminal to the front
OPENER="$HOME/Applications/Nvim.app"
OPENER_ID=local.dotfiles.nvim
OPENER_EXTS="ascx asp aspx bash bash_login bash_logout bash_profile bashrc bat bowerrc c c++ cc cfg cjs clj cljs cljx clojure cls cmake cmd coffee config containerfile cpp cs cshtml csproj csx ctp cxx dart diff dockerfile dot dtd editorconfig edn erb eyaml eyml fs fsi fsscript fsx gemspec gitattributes gitconfig gitignore go gradle groovy h h++ handlebars hbs hh hpp hxx ini ipynb jade jav java jscsrc jshintrc jshtm json jsp jsx less lock lua m makefile markdown md mdoc mdown mdtext mdtxt mdwn mk mkd mkdn ml mli mm php phtml pl6 plist pm6 pod pp profile properties ps1 psd1 psgi psm1 pug r rb rhistory rprofile rs rst rt sass scss sql swift t tex toml ts tsx vb vue wxi wxl wxs xaml yaml yml zlogin zlogout zprofile zshenv zshrc conf env kt vim csv tsv"
opener_src() { printf 'on open fs\nset a to ""\nrepeat with f in fs\nset a to a & " " & quoted form of POSIX path of f\nend repeat\ndo shell script "%s/rex/open-file.sh" & a & " >/dev/null 2>&1 &"\nend open\n' "$DOT"; }
# openers_js get: the extensions another app still opens;  openers_js set EXT...: ask macOS to give those to Nvim.app (a dialog each)
openers_js() {
    local verb=$1; shift; [ $# -gt 0 ] || set -- $OPENER_EXTS
    osascript -l JavaScript - "$verb" "$OPENER_ID" "$OPENER" "$@" <<'JS'
ObjC.import('AppKit');
function run(a) {
  $.NSBundle.bundleWithPath('/System/Library/Frameworks/UniformTypeIdentifiers.framework').load;
  const UTType = $.NSClassFromString('UTType');
  const left = [], ws = $.NSWorkspace.sharedWorkspace;
  for (const e of a.slice(3)) {
    const t = UTType.typeWithFilenameExtension(e);
    if (t.isNil()) continue;
    if (a[0] === 'set') { ws.setDefaultApplicationAtURLToOpenContentTypeCompletionHandler($.NSURL.fileURLWithPath(a[2]), t, $()); continue; }
    const u = ws.URLForApplicationToOpenContentType(t);
    const id = u.isNil() ? '' : ObjC.unwrap($.NSBundle.bundleWithURL(u).bundleIdentifier);
    if (id !== a[1]) left.push(e);
  }
  if (a[0] === 'set') $.NSRunLoop.currentRunLoop.runUntilDate($.NSDate.dateWithTimeIntervalSinceNow(2));
  return left.join(' ');
}
JS
}
# types macOS has already asked you about once (or you said no to): whatever you chose stays, they are never asked again
OPENER_ASKED="$HOME/.local/state/dotfiles/openers-asked"
# openers_left: extensions another app opens and you were never asked about (fails when macOS can't be asked)
openers_left() { local l e o=(); l="$(openers_js get)" || return 1; for e in $l; do grep -qsxF -- "$e" "$OPENER_ASKED" || o+=("$e"); done; echo "${o[*]-}"; }
# rank Owner: wins over editors that only claim a type, without macOS asking
opener_types() { jq -nc --arg e "$OPENER_EXTS" '[{CFBundleTypeName:"Text and code",CFBundleTypeRole:"Editor",LSHandlerRank:"Owner",CFBundleTypeExtensions:($e/" ")}]'; }
opener_built() { [ -d "$OPENER" ] && [ "$(cat "$OPENER/Contents/Resources/source.txt" 2>/dev/null)" = "$(opener_src; echo "$OPENER_EXTS")" ]; }
st_openers() {
    local l; opener_built || { echo "bad|Nvim.app (opens code files in Rex) not built"; return; }
    l="$(openers_left 2>/dev/null)" || { echo "bad|could not ask macOS what opens them"; return; }
    [ -z "$l" ] && echo "ok|$(wc -w <<<"$OPENER_EXTS" | tr -d ' ') file types: nvim (Rex), or the app you chose" || echo "bad|other apps still open: $l"
}
fix_openers() {
    local p="$OPENER/Contents/Info.plist" l src a=0
    if ! opener_built; then
        src="$(mktemp -d)/nvim.applescript"; opener_src >"$src"; { opener_src; echo "$OPENER_EXTS"; } >"$src.txt"
        run mkdir -p "$HOME/Applications"; [ ! -e "$OPENER" ] || run rm -rf "$OPENER"
        run osacompile -o "$OPENER" "$src" || return 1
        run cp "$src.txt" "$OPENER/Contents/Resources/source.txt"
        run plutil -replace CFBundleIdentifier -string "$OPENER_ID" "$p"
        run plutil -replace LSUIElement -bool true "$p"
        run plutil -replace CFBundleDocumentTypes -json "$(opener_types)" "$p"
        run codesign --force --sign - "$OPENER" || return 1
        run /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$OPENER"
    fi
    dry && return 0
    l="$(openers_left)" || return 1; [ -z "$l" ] && return 0
    # an app chosen by hand keeps a type until macOS asks: one dialog per type, so never without a yes
    warn "still opened by other apps: $l"
    [ "${YES_ALL:-0}" = 1 ] && return 0   # -y never means a stack of dialogs
    ask "macOS shows one 'Use Nvim' dialog per type for these ($(wc -w <<<"$l" | tr -d ' ')). Show them now? Asked only this once." && a=1
    mkdir -p "${OPENER_ASKED%/*}"; printf '%s\n' $l >>"$OPENER_ASKED"
    [ "$a" = 0 ] || { show openers_js set $l; openers_js set $l >/dev/null; }
}
title() { case $1 in deps) echo "Dependencies" ;; node) echo "mdgen node helpers" ;; links) echo "Symlinks + ~/external files" ;;
    settings) echo "Settings (~/external/dotfiles.toml)" ;; tickets) echo "Ticket .envrc (direnv)" ;; rex) echo "Rex terminal" ;; herdr) echo "herdr leftovers (retired)" ;;
    sudo) echo "sudo cache" ;; macos) echo "macOS settings" ;; openers) echo "Code files open in nvim (Rex)" ;; *) echo "$1 (app)" ;; esac; }

# run_items NAME...: each fix under a heading; a failure is reported and the rest still run
run_items() {
    local i f=()
    for i in "$@"; do hd "$(title "$i")"; "fix_$i" || { warn "$i failed: retry the ✘ command above"; f+=("$i"); }; done
    ((${#f[@]} == 0))
}

# needs_sudo ITEM...: true if one of these asks for the password (deps and apps ask by themselves, only when they must)
needs_sudo() { local i; for i in "$@"; do case $i in sudo | macos | shell) return 0 ;; esac; done; return 1; }

# ---- install: every item that is not ✔ yet, no questions (the apps ask once unless -y); nothing to do = no password, no pop-ups ----

install() {
    local i st todo=() apps=()
    for i in ${ITEMS/herdr /}; do   # herdr removal deletes apps: only from the menu, after its question
        IFS='|' read -r st _ <<<"$("st_$i")"; [ "$st" = ok ] && continue
        case $i in bansho | twigly | dbVoiceAnywhere | lens | dbDB) apps+=("$i") ;; *) todo+=("$i") ;; esac
    done
    if ((${#apps[@]})); then
        if ! dry && [ ! -t 0 ]; then echo "Non-interactive: skipping the apps (${apps[*]}). Run: $DOT/setup.sh apps"   # they need a person for the privacy panes
        elif ask "Install/update these apps too: ${apps[*]}? Your ~/external settings are kept."; then todo+=("${apps[@]}"); fi
    fi
    ((${#todo[@]})) || { ok "nothing to do: every item is ✔"; return 0; }
    if ! dry && needs_sudo "${todo[@]}"; then sudo_keepalive || exit 1; fi
    run_items "${todo[@]}" || true
    dry && { echo; echo "Plan only: nothing was changed. Run it: $DOT/setup.sh install"; return 0; }
    echo; echo "Done. Backups (if any) are under: $BACKUP_PREFIX-*   Re-check: $DOT/setup.sh check"
}

# ---- menu: plain ./setup.sh ----

menu() {
    local i n=0 st d all=() bads=() pick=() a w
    hd "dotfiles: this Mac   (./setup.sh check = full report, plan = every install command)"
    for i in $ITEMS; do
        n=$((n + 1)); all+=("$i"); IFS='|' read -r st d <<<"$("st_$i")"
        if [ "$st" = ok ]; then printf '  %2d \033[32m✔\033[0m %-16s \033[2m%s\033[0m\n' "$n" "$i" "$d"
        else printf '  %2d \033[31m✘\033[0m %-16s %s\n' "$n" "$i" "$d"; bads+=("$i"); fi
    done
    printf '   e   edit ~/external/dotfiles.toml (settings)    l   logs    q   quit\n'
    printf '\033[2m   one app only: %s apps lens   (bansho | twigly | dbVoiceAnywhere | lens | dbDB; keeps ~/external)\033[0m\n' "$(tl "$DOT/setup.sh")"
    if [ "${YES_ALL:-0}" = 1 ]; then a=""; else
        read -rp "Fix which? [enter = every ✘ (${#bads[@]}), numbers like 1 7, a = all] " a || a=q; fi
    case "$a" in
        q*) return 0 ;;
        e) [ -f "$SETTINGS" ] || settings_fix; "${EDITOR:-nvim}" "$SETTINGS"; return 0 ;;
        l) logs_cmd; return 0 ;;
        a) pick=("${all[@]}") ;;
        "") pick=("${bads[@]}") ;;
        *) for w in $a; do [[ $w =~ ^[0-9]+$ ]] && ((w >= 1 && w <= ${#all[@]})) && pick+=("${all[w - 1]}") || { warn "skipping '$w'"; }; done ;;
    esac
    ((${#pick[@]})) || { echo "Nothing to fix."; return 0; }
    hd "Plan: ${pick[*]}"
    (export DRY=1; run_items "${pick[@]}") || true
    echo
    ask "Run these commands?" || { echo "Nothing changed."; return 0; }
    if needs_sudo "${pick[@]}"; then sudo_keepalive || exit 1; fi
    run_items "${pick[@]}" && ok "done: ${pick[*]}" || warn "some items failed (above); ./setup.sh check for details"
}

# ---- configs + logs: configs.toml says where everything lives ----

# configs_list: configs.toml as "NAME|KIND|PATTERN" (~ expanded; KIND = app | config | optional | secret | logs)
configs_list() {
    awk -v H="$HOME" '
        /^[[:space:]]*#/ { next }
        /^\[/ { name = $0; gsub(/[][]/, "", name); next }
        /^[a-z]+[[:space:]]*=/ { kind = $1 }
        { s = $0; while (match(s, /"[^"]*"/)) { v = substr(s, RSTART + 1, RLENGTH - 2); s = substr(s, RSTART + RLENGTH); sub(/^~/, H, v); print name "|" kind "|" v } }' "$DOT/configs.toml"
}

# configs_files: "NAME|KIND|PATH|yes/no (exists)" for installed apps; a pattern gives its matches in the newest folder (bansho: today's)
configs_files() {
    local name kind pat app="" skip="" got
    while IFS='|' read -r name kind pat; do
        [ "$name" = "$app" ] || { app=$name; skip=""; }
        if [ "$kind" = app ]; then [ -e "/Applications/$pat.app" ] || skip=1; continue; fi
        [ -z "$skip" ] || continue
        got="$(compgen -G "$pat" | sort)"
        if [ -z "$got" ]; then echo "$name|$kind|$pat|no"
        else awk -v pre="$name|$kind|" '{ d = $0; sub(/\/[^\/]*$/, "", d); if (d != last) n = 0; last = d; f[++n] = $0 } END { for (i = 1; i <= n; i++) print pre f[i] "|yes" }' <<<"$got"; fi
    done < <(configs_list) | awk -F'|' '!seen[$3]++'   # listed as secret first = not a log too
}

# configs [NAME | --raw]
configs_cmd() {
    local name kind f there last=""
    if [ "${1:-}" = --raw ]; then configs_files | awk -F'|' '$4 == "yes" { print $1 "|" $2 "|" $3 }'; return; fi
    while IFS='|' read -r name kind f there; do
        [ -n "${1:-}" ] && [ "$name" != "$1" ] && continue
        [ "$name" = "$last" ] || { hd "$name"; last=$name; }
        if [ "$there" = yes ]; then printf '  %-9s %s  \033[2m%s, %s\033[0m\n' "$kind" "$(tl "$f")" "$(du -hL "$f" | cut -f1 | tr -d ' ')" "$(stat -L -f '%Sm' -t '%F %R' "$f")"
        elif [ "$kind" = config ]; then printf '  %-9s \033[31m%s  missing\033[0m\n' "$kind" "$(tl "$f")"
        else printf '  \033[2m%-9s %s  (not there)\033[0m\n' "$kind" "$(tl "$f")"; fi
    done < <(configs_files)
    [ -n "$last" ] || { echo "nothing listed for ${1:-} in $(tl "$DOT/configs.toml")"; return 1; }
}

# logs [NAME]: list them; with NAME, the last 40 lines of each
logs_cmd() {
    local name kind f there
    if [ -z "${1:-}" ]; then configs_files | grep '|logs|' | while IFS='|' read -r name kind f there; do
        [ "$there" = yes ] && printf '  %-16s %s  \033[2m%s, %s\033[0m\n' "$name" "$(tl "$f")" "$(du -h "$f" | cut -f1 | tr -d ' ')" "$(stat -f '%Sm' -t '%F %R' "$f")" ||
            printf '  %-16s %s  \033[2m(not written yet)\033[0m\n' "$name" "$(tl "$f")"
    done; return; fi
    configs_files | grep "^$1|logs|.*|yes\$" | while IFS='|' read -r name kind f there; do hd "$(tl "$f")"; show tail -n 40 "$f"; tail -n 40 "$f"; done
}

# configs_check: a listed config is missing, a file in the usual places is not listed, or an app logs somewhere else than configs.toml says
configs_check() {
    local e=0 pats name kind pat f app h where="add it to $DOT/configs.toml"
    pats="$(configs_list | awk -F'|' '$2 != "app" { print $3 }')"
    listed() { local p; while IFS= read -r p; do [[ $1 == $p ]] && return 0; done <<<"$pats"; return 1; }
    while IFS='|' read -r name kind f _; do bad "$name: $(tl "$f") missing" "moved? update $DOT/configs.toml"; e=1; done < <(configs_files | grep '|config|.*|no$')
    while IFS= read -r f; do listed "$f" || { bad "not listed: $(tl "$f")" "$where"; e=1; }; done < <(
        { echo "$HOME/external"; sed 's|/[^/]*$||' <<<"$pats" | grep "^$HOME/external/"; } | sort -u | while IFS= read -r pat; do
            find "$pat" -maxdepth 1 \( -type f -o -type l \) ! -name '*.bak' ! -name '*.old' ! -name '*.lock' ! -name '*.pre-*' ! -name '*.sw?' ! -name .DS_Store 2>/dev/null; done
        configs_list | awk -F'|' '$2 == "logs" && $3 ~ /\/Library\/Logs\// { sub(/\/[^\/]*$/, "", $3); print $3 }' | sort -u | while IFS= read -r pat; do compgen -G "$pat/*.log"; done)
    while IFS='|' read -r name _ _ app; do
        h="/Applications/$app.app/Contents/Resources/setup.sh"
        [ -n "$name" ] || continue
        grep -q "^\[$name\]" "$DOT/configs.toml" || { bad "$name has no section in configs.toml" "$where"; e=1; }
        [ -x "$h" ] || continue
        while IFS= read -r f; do [ -z "$f" ] || listed "$f" || { bad "$name also logs to $(tl "$f")" "$where"; e=1; }; done < <("$h" logs 2>/dev/null)
    done <<<"$APPS"
    return $e
}

# ---- apps: bansho, twigly, dbVoiceAnywhere, lens, dbDB from the one GitHub release each repo's `make release` publishes ----
# Per app: browser download to ~/Downloads (`open`; curl is unreliable at work) → unzip → xattr -cr → stop it → swap /Applications/X.app (sudo only if not writable) → the app's own
# Contents/Resources/setup.sh install. Everything app-specific (login items, old names, privacy panes)
# lives in that hook (CONVENTIONS.md); this file only knows where each release is. On a signature change
# (first install) stale grants are reset and the hook's `permissions` opens the panes.

# name | owner/repo | release zip | App (/Applications/App.app)
APPS="
bansho|DanielBaker1994/bansho|bansho.zip|bansho
twigly|DanielBaker1994/twigly|Twigly.zip|Twigly
dbVoiceAnywhere|DanielBaker1994/dbVoiceAnywhere|dbVoiceAnywhere.zip|dbVoiceAnywhere
lens|DanielBaker1994/lens|Lens.zip|Lens
dbDB|DanielBaker1994/dbDatabase|dbDB.zip|dbDB
"
AGENTS="$HOME/Library/LaunchAgents"
DOWNLOADS="${DOWNLOADS:-$HOME/Downloads}"   # where the browser saves
WAIT_SECS="${WAIT_SECS:-600}"               # how long to wait for it

# dl_found STEM APP: this app's downloads (browsers add " (1)" or "-1"; Safari may unzip to APP.app)
dl_found() {
    local f
    for f in "$DOWNLOADS/$1.zip" "$DOWNLOADS/$1 ("*").zip" "$DOWNLOADS/$1-"[0-9]*".zip" "$DOWNLOADS/$2.app"; do
        [ -e "$f" ] && printf '%s\n' "$f"
    done
    return 0
}

# fetch STEM APP URL: offer to delete old downloads, open URL, wait for the new file (path in GOT)
fetch() {
    local stem=$1 app=$2 url=$3 f before t=0 olds=()
    GOT="$DOWNLOADS/$stem.zip"
    while IFS= read -r f; do [ -n "$f" ] && olds+=("$f"); done < <(dl_found "$stem" "$app")
    if ((${#olds[@]})); then
        echo "Old downloads of $app:"; for f in "${olds[@]}"; do echo "  $(tl "$f")"; done
        if ask "Delete them?"; then run rm -rf "${olds[@]}" || return 1; fi
    fi
    before="$(dl_found "$stem" "$app")"   # anything still there is old: never installed
    run open "$url" || return 1
    echo "  waiting for $(tl "$GOT") (up to $((WAIT_SECS / 60)) min; sign in to GitHub if the browser asks; ctrl+c stops)"
    dry && return 0
    while ((t < WAIT_SECS)); do
        while IFS= read -r f; do
            [ -n "$f" ] && ! grep -qxF -- "$f" <<<"$before" || continue
            case $f in
                *.zip) unzip -tqq "$f" >/dev/null 2>&1 || continue ;;   # half-written: not yet
                *) [ -f "$f/Contents/Info.plist" ] || continue ;;
            esac
            GOT="$f"; ok "downloaded $(tl "$f")"; return 0
        done < <(dl_found "$stem" "$app")
        sleep 2; t=$((t + 2))
    done
    warn "nothing arrived in $(tl "$DOWNLOADS") after ${WAIT_SECS}s"
    return 1
}

# kept NAME: this app's settings that exist (installs never delete or overwrite them)
kept() {
    local p out="" n=$1
    [ "$n" != dbDB ] || n=dbdatabase   # its folders keep the old name
    for p in "$HOME/external/$n" "$HOME/external/$n.toml"; do [ -e "$p" ] && out+=" $(tl "$p")"; done
    echo "${out:- ~/external (nothing for $1 yet)}"
}

# hook APP.app VERB: the app's own setup.sh (DRY=1: it prints its commands); false if the bundle has none
hook() {
    local h="$1/Contents/Resources/setup.sh"
    [ -x "$h" ] || return 1
    if dry; then   # only a hook with our helpers understands DRY=1 (an older one would really run)
        show "$h" "$2"; [ "$(helpers "$h")" = "$(helpers "$DOT/setup.sh")" ] && "$h" "$2"; return 0
    fi
    run "$h" "$2"
}

# stop APP.app: boot out every login agent that launches it (KeepAlive would respawn it), then kill it
stop_app() {
    local dst=$1 pat="/${1##*/}/Contents/MacOS/" p
    for p in "$AGENTS"/*.plist; do grep -qsF -e "$dst/" -e "$dst<" "$p" && try launchctl bootout "gui/$(id -u)" "$p"; done
    try pkill -f "$pat"
    dry && return 0
    for _ in $(seq 30); do pgrep -f "$pat" >/dev/null || return 0; sleep 0.1; done
    try pkill -9 -f "$pat"; sleep 0.3
}

# apps [bansho|twigly|dbVoiceAnywhere|lens|dbDB|FILE.zip ...]: none = all of them, latest release
apps() (
    set -euo pipefail
    export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
    local FAILED=() WANT=() a w name repo asset app
    die() { printf '\033[31msetup.sh apps: %s\033[0m\n' "$*" >&2; exit 1; }
    req() { codesign -d -r- "$1" 2>&1 | sed -n 's/^designated => //p' || true; }
    plist() { /usr/libexec/PlistBuddy -c "Print :$2" "$1/Contents/Info.plist" 2>/dev/null || true; }
    install_one() {
        local name=$1 repo=$2 asset=$3 app=$4 zip=$5
        local dst="/Applications/$app.app" tmp old="" new="" want="" got tag url
        # the exact latest tag from the API: the releases/latest redirect can lag minutes behind a new release
        tag="$(latest_tag "$repo")"
        if [ -n "$tag" ]; then url="https://github.com/$repo/releases/download/$tag/$asset"
        else url="https://github.com/$repo/releases/latest/download/$asset"; fi
        printf '\n\033[1;36m== %s %s ==\033[0m\n' "$name" "${zip:+(from $zip)}${zip:-${tag:-latest}}"
        echo "  replaces: $dst"
        echo "  keeps:   $(kept "$name")   (your settings: not deleted)"
        if [ -z "$zip" ]; then
            fetch "${asset%.zip}" "$app" "$url" || { FAILED+=("$url"); return 0; }
            zip="$GOT"
        fi
        tmp="$(mktemp -d)"
        case "$zip" in
            *.app) run ditto "$zip" "$tmp/$app.app" ;;   # Safari unzipped it
            *) run ditto -x -k "$zip" "$tmp" ;;
        esac
        dry || [ -d "$tmp/$app.app" ] || die "$zip has no $app.app"
        run xattr -cr "$tmp/$app.app"   # quarantine: the builds are not notarized
        if ! dry; then
            new="$(req "$tmp/$app.app")"; old="$([ -e "$dst" ] && req "$dst" || true)"; want="$(plist "$tmp/$app.app" CFBundleShortVersionString)"
        fi
        # sudo only when this user can't replace the bundle (admins own /Applications/X.app: no password, runs unattended)
        local S=(); { [ -w /Applications ] && { [ ! -e "$dst" ] || [ -w "$dst" ]; }; } || S=(sudo)
        [ -z "${S[*]-}" ] || dry || sudo_keepalive || die "sudo failed"   # the password is asked only here, when a swap needs it
        stop_app "$dst"
        dry || ! pgrep -f "/$app.app/Contents/MacOS/" >/dev/null || die "$app is still running; quit it and re-run"
        # flush the old bundle completely, and prove it is gone before the new one goes in
        if [ -e "$dst" ]; then
            run ${S[@]+"${S[@]}"} rm -rf "$dst"
            dry || [ ! -e "$dst" ] || die "could not remove $dst"
        fi
        run ${S[@]+"${S[@]}"} mv "$tmp/$app.app" "$dst"
        rm -rf "$tmp"
        if ! dry; then
            got="$(plist "$dst" CFBundleShortVersionString)"
            [ -n "$got" ] && [ "$got" = "$want" ] || die "$dst is not the new build (want $want, got ${got:-nothing})"
            ok "installed $app $got"
        fi
        # the app's own steps; an old build without a hook just gets launched
        hook "$dst" install || { if dry; then warn "plan: the installed $app has no hook yet; the downloaded build may"; else warn "$app has no Contents/Resources/setup.sh (older build): only launching it"; fi; run open -g "$dst"; }
        if [ "$new" != "$old" ]; then   # grants are keyed to the signature; stale ones fail silently
            try tccutil reset All "$(plist "$dst" CFBundleIdentifier)"
            printf '\n\033[1;36m== %s permissions (once per Mac: they survive updates) ==\033[0m\n' "$app"
            hook "$dst" permissions || true
        fi
    }

    for a in "$@"; do
        case "$a" in
        bansho|twigly|dbVoiceAnywhere|lens|dbDB) WANT+=("$a|") ;;
        *.zip)
            [ -f "$a" ] || die "no such file: $a"
            case "$(basename "$a")" in   # browsers may add " (1)"
                bansho*) WANT+=("bansho|$a") ;; Twigly*) WANT+=("twigly|$a") ;;
                dbVoiceAnywhere*) WANT+=("dbVoiceAnywhere|$a") ;; Lens*) WANT+=("lens|$a") ;;
                dbDB*) WANT+=("dbDB|$a") ;;
                *) die "$a is not bansho.zip, Twigly.zip, dbVoiceAnywhere.zip, Lens.zip or dbDB.zip" ;;
            esac ;;
        *) die "unknown argument: $a (bansho | twigly | dbVoiceAnywhere | lens | dbDB | FILE.zip)" ;;
        esac
    done
    [ "${#WANT[@]}" -gt 0 ] || WANT=("bansho|" "twigly|" "dbVoiceAnywhere|" "lens|" "dbDB|")
    [ "$(id -u)" != 0 ] || die "run as yourself — it asks for the password itself"

    for w in "${WANT[@]}"; do
        IFS='|' read -r name repo asset app <<<"$(grep "^${w%%|*}|" <<<"$APPS")"
        install_one "$name" "$repo" "$asset" "$app" "${w#*|}"
    done
    if [ "${#FAILED[@]}" -gt 0 ]; then
        printf '\n\033[31mNot installed. Download each link yourself, then: %s apps ~/Downloads/<file>.zip\033[0m\n' "$DOT/setup.sh"
        printf '  %s\n' "${FAILED[@]}"
        exit 1
    fi
)

# ✔/✘ per app: installed? then the app's own `setup.sh check`; ✘ when its shared helpers drift from ours
apps_check() {
    local name app dst h mine
    mine="$(helpers "$DOT/setup.sh")"
    while IFS='|' read -r name _ _ app; do
        [ -n "$name" ] || continue
        dst="/Applications/$app.app" h="$dst/Contents/Resources/setup.sh"
        if [ ! -e "$dst" ]; then bad "$name not installed" "$DOT/setup.sh apps $name"; continue; fi
        if [ ! -x "$h" ]; then bad "$name: older build without Contents/Resources/setup.sh" "$DOT/setup.sh apps $name"; continue; fi
        printf '  %s %s\n' "$name" "$(plist_v "$dst")"
        "$h" check | sed 's/^/  /'
        [ "$(helpers "$h")" = "$mine" ] || bad "$name: shared helpers differ from ~/.dotfiles/setup.sh" "copy the block between the 'shared helpers' markers"
    done <<<"$APPS"
}
helpers() { sed -n '/^# ---- shared helpers v1/,/^# ---- end shared helpers ----$/p' "$1"; }
plist_v() { /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$1/Contents/Info.plist" 2>/dev/null; }

# ---- remote: OSC 52 clipboard for vim on a box you ssh into (vim-tiny is fine; whole lines only) ----
# Test on the box: echo hello | ~/bin/clip, then Cmd-V on the Mac. Safe to run twice.
remote_clip() {
    ssh "$1" 'sh -s' <<'REMOTE'
mkdir -p ~/bin
cat > ~/bin/clip <<'CLIP'
#!/bin/sh
printf '\033]52;c;%s\a' "$(base64 | tr -d '\n')" > /dev/tty
CLIP
chmod +x ~/bin/clip
grep -q '~/bin/clip' ~/.vimrc 2>/dev/null || cat >> ~/.vimrc <<'VIMRC'
nnoremap yy  yy:silent '[,']w !~/bin/clip<CR>:redraw!<CR>
nnoremap Y   yy:silent '[,']w !~/bin/clip<CR>:redraw!<CR>
nnoremap yip yip:silent '[,']w !~/bin/clip<CR>:redraw!<CR>
nnoremap yap yap:silent '[,']w !~/bin/clip<CR>:redraw!<CR>
vnoremap y   y:silent '[,']w !~/bin/clip<CR>:redraw!<CR>
nnoremap gy  :silent '[,']w !~/bin/clip<CR>:redraw!<CR>
VIMRC
echo "clipboard ready: ~/bin/clip + ~/.vimrc yank maps"
REMOTE
}

[ "${1:-}" = -y ] && { export YES_ALL=1; shift; }
case "${1:-}" in
    "") if [ -t 0 ]; then menu; else install; fi ;;
    install) install ;;
    plan) shift; export DRY=1; if [ "${1:-}" = apps ]; then shift; apps "$@"; else install; fi ;;
    check) check ;;
    theme) theme_cmd 2>&1 | tee >(pbcopy) ;;
    fix) links_fix; settings_fix; history_import; fix_rex ;;
    logs) shift; logs_cmd "$@" ;;
    configs) shift; configs_cmd "$@" ;;
    deps) deps_fix ;;
    sudo-cache) sudo_cache_fix && { [ "$(setting sudo_cache)" != false ] || setting_set sudo_cache true; } ;;
    apps) shift; apps "$@" ;;
    remote) [ -n "${2:-}" ] || { echo "usage: ./setup.sh remote HOST" >&2; exit 2; }; remote_clip "$2" ;;
    test) shift; python3 "$MDGEN" test "$@" && run python3 -m unittest discover -s "$DOT/rex" -p 'test_*.py' && run "$DOT/rex/test_newsession.sh" && run nvim -l "$DOT/rex/test_history.lua" ;;
    node) python3 "$MDGEN" node ;;
    *) sed -n '2,20p' "$0" >&2; exit 2 ;;
esac
