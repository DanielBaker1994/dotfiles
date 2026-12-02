#!/usr/bin/env bash
set -uo pipefail

SL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BACKUP_PREFIX="${BACKUP_PREFIX:-/tmp/backup_configs}"

command -v ok   >/dev/null 2>&1 || ok()   { printf '\033[32m  \342\234\224 %s\033[0m\n' "$*"; }
command -v fail >/dev/null 2>&1 || fail() { printf '\033[31m  \342\234\230 %s\033[0m\n' "$*"; }
command -v warn >/dev/null 2>&1 || warn() { printf '\033[33m  ! %s\033[0m\n' "$*"; }
command -v step >/dev/null 2>&1 || step() { printf '\n\033[1;36m== %s\033[0m\n' "$*"; }
command -v info >/dev/null 2>&1 || info() { printf '\033[2m    %s\033[0m\n' "$*"; }

_sl_usage() {
    printf '%s\n' \
        'symlinks.sh — validate / repair this repo'"'"'s dotfile symlinks' \
        '' \
        '  ./symlinks.sh            report + prompt to fix' \
        '  ./symlinks.sh validate   same' \
        '  ./symlinks.sh --check    read-only; exit 1 if wrong' \
        '  ./symlinks.sh --fix      repair without asking'
}

_sl_manifest() {
    printf '%s\n' \
        "$HOME/.bash_profile|$SL_DIR/bash/.bash_profile" \
        "$HOME/.bashrc|$SL_DIR/bash/.bashrc" \
        "$HOME/.inputrc|$SL_DIR/bash/.inputrc" \
        "$HOME/.tmux.conf|$SL_DIR/tmux/.tmux.conf" \
        "$HOME/.config/nvim|$SL_DIR/nvim" \
        "$HOME/.config/sesh|$SL_DIR/sesh" \
        "$HOME/.config/starship.toml|$SL_DIR/starship/starship.toml" \
        "$HOME/.config/herdr/config.toml|$SL_DIR/herdr/config.toml" \
        "$HOME/.config/lazygit/config.yml|$SL_DIR/lazygit/config.yml" \
        "$HOME/.config/ghostty|$SL_DIR/ghostty" \
        "$HOME/.config/git/config|$SL_DIR/git/config" \
        "$HOME/.config/aerospace/aerospace.toml|$SL_DIR/aerospace/aerospace.toml" \
        "$HOME/.config/borders/bordersrc|$SL_DIR/borders/bordersrc" \
        "$HOME/Library/Application Support/com.mitchellh.ghostty/config.ghostty|$SL_DIR/ghostty/config.ghostty" \
        "$HOME/.local/bin/apps-update|$SL_DIR/apps/apps-update.sh"
}

_sl_stale() {
    printf '%s\n' \
        "$HOME/.kitty" \
        "$HOME/.config/kitty" \
        "$HOME/tmux_connect.sh"
}

_sl_build_manifest() {
    MAN_TARGET=()
    MAN_SOURCE=()
    local line t s
    while IFS= read -r line; do
        t="${line%%|*}"
        s="${line#*|}"
        MAN_TARGET+=("$t")
        MAN_SOURCE+=("$s")
    done < <(_sl_manifest)
}

_sl_state() {
    local t="$1" s="$2" rt rs
    [ -e "$s" ] || { printf 'BROKEN'; return; }
    rt="$(cd "$t" 2>/dev/null && pwd -P)"
    rs="$(cd "$s" 2>/dev/null && pwd -P)"
    [ -n "$rt" ] && [ "$rt" = "$rs" ] && { printf 'OK'; return; }
    if [ -L "$t" ]; then
        [ "$(readlink "$t")" = "$s" ] && printf 'OK' || printf 'WRONG'
    elif [ -e "$t" ]; then
        printf 'CONFLICT'
    else
        printf 'MISSING'
    fi
}

_sl_repair() {
    local -a idx=("$@")
    [ "${#idx[@]}" -eq 0 ] && return 0
    local backup i t s rel
    backup="$BACKUP_PREFIX-$(date +%s)"
    mkdir -p "$backup"
    for i in "${idx[@]}"; do
        t="${MAN_TARGET[$i]}"; s="${MAN_SOURCE[$i]}"
        if [ ! -e "$s" ]; then warn "skip (source missing): ~${s#"$HOME"}"; continue; fi
        [ -L "$t" ] && rm "$t"
        if [ -e "$t" ]; then
            rel="${t#"$HOME"/}"
            mkdir -p "$backup/$(dirname "$rel")"
            mv "$t" "$backup/$rel"
            warn "backed up ~${t#"$HOME"} -> $backup/"
        fi
        mkdir -p "$(dirname "$t")"
        ln -s "$s" "$t"
        ok "~${t#"$HOME"} -> ~${s#"$HOME"}"
    done
}

_sl_remove_stale() {
    local st t
    while IFS= read -r t; do
        [ -L "$t" ] || continue
        st="$(readlink "$t")"
        case "$st" in
            "$SL_DIR"/*)
                [ -e "$t" ] && continue   # still valid
                rm "$t"
                warn "removed stale link ~${t#"$HOME"} -> ~${st#"$HOME"}"
                ;;
        esac
    done < <(_sl_stale)
}

# sesh/sesh.toml imports ~/external/sesh.toml, and sesh panics (breaking the
# herdr prefix+w picker) when an import is missing. Create an empty one if
# there is none; never touch an existing file or link (~/home_server's
# install.sh replaces it with a link to its sessions).
_sl_placeholders() {
    local f
    for f in "$HOME/external/sesh.toml" "$HOME/external/sesh-created.toml"; do
        [ -e "$f" ] || [ -L "$f" ] && continue
        mkdir -p "${f%/*}"
        printf '# machine-local sesh sessions (imported by ~/.dotfiles/sesh/sesh.toml)\n' >"$f"
        ok "created empty ~${f#"$HOME"} (sesh import target)"
    done
}

# AeroSpace reads ~/.aerospace.toml BEFORE ~/.config/aerospace/aerospace.toml,
# so a stray one silently shadows ours. Move it aside.
_sl_shadows() {
    local f="$HOME/.aerospace.toml" b
    { [ -e "$f" ] || [ -L "$f" ]; } || return 0
    [ "$(readlink "$f" 2>/dev/null)" = "$SL_DIR/aerospace/aerospace.toml" ] && return 0
    b="$BACKUP_PREFIX-shadow-$(date +%s)"; mkdir -p "$b"
    mv "$f" "$b/" && warn "moved shadowing ~/.aerospace.toml -> $b/"
}

# ~/.gitconfig used to be a symlink to this repo, so every machine got this
# repo's user.name/email. It is machine-local now (only aliases are shared, via
# ~/.config/git/config). If it is still a link into the repo, turn it into a
# real file with the same identity/credential settings, minus the aliases.
_sl_gitconfig_migrate() {
    local f="$HOME/.gitconfig"
    [ -L "$f" ] || return 0
    case "$(readlink "$f")" in "$SL_DIR"/*) ;; *) return 0 ;; esac
    local tmp; tmp="$(mktemp)"
    if ! cp -L "$f" "$tmp" 2>/dev/null; then
        rm -f "$tmp"
        warn "~/.gitconfig links to a missing file; leaving it (set identity: git config --global user.name/email)"
        return 0
    fi
    rm "$f" && mv "$tmp" "$f"
    git config -f "$f" --remove-section alias 2>/dev/null
    git config -f "$f" --remove-section filter.lfs 2>/dev/null
    warn "~/.gitconfig is now a machine-local file (was a link into the repo); check user.name/email"
}

validate_sym_links() {
    local mode="${1:-prompt}"
    _sl_build_manifest
    step "symlinks (.dotfiles)"
    info "repo = $SL_DIR"
    local i t s st f bad=0 total=0 stale=0
    local -a bad_idx=()
    for i in "${!MAN_TARGET[@]}"; do
        t="${MAN_TARGET[$i]}"; s="${MAN_SOURCE[$i]}"
        total=$((total + 1))
        st="$(_sl_state "$t" "$s")"
        case "$st" in
            OK)       printf '  \033[32m\342\234\224\033[0m %s \033[2m-> %s\033[0m\n' "~${t#"$HOME"}" "~${s#"$HOME"}" ;;
            MISSING)  printf '  \033[33m\302\267\033[0m %s  \033[2m(missing -> %s)\033[0m\n' "~${t#"$HOME"}" "~${s#"$HOME"}"; bad=$((bad + 1)); bad_idx+=("$i") ;;
            WRONG)    printf '  \033[31m\342\234\230\033[0m %s  \033[2m(points to %s, expected %s)\033[0m\n' "~${t#"$HOME"}" "$(readlink "$t")" "~${s#"$HOME"}"; bad=$((bad + 1)); bad_idx+=("$i") ;;
            CONFLICT) printf '  \033[31m\342\234\230\033[0m %s  \033[2m(real file/dir in the way)\033[0m\n' "~${t#"$HOME"}"; bad=$((bad + 1)); bad_idx+=("$i") ;;
            BROKEN)   printf '  \033[31m\342\234\230\033[0m %s  \033[2m(source missing: %s)\033[0m\n' "~${t#"$HOME"}" "~${s#"$HOME"}"; bad=$((bad + 1)) ;;
        esac
    done
    while IFS= read -r t; do
        [ -L "$t" ] || continue
        case "$(readlink "$t")" in
            "$SL_DIR"/*) [ -e "$t" ] || { printf '  \033[33m\342\232\240\033[0m %s  \033[2m(stale -> %s)\033[0m\n' "~${t#"$HOME"}" "$(readlink "$t")"; stale=$((stale + 1)); } ;;
        esac
    done < <(_sl_stale)

    for f in sesh.toml sesh-created.toml; do
        if [ -e "$HOME/external/$f" ]; then
            printf '  \033[32m\342\234\224\033[0m %s\n' "~/external/$f (sesh import target)"
        else
            printf '  \033[31m\342\234\230\033[0m %s  \033[2m(missing: sesh will panic; run --fix)\033[0m\n' "~/external/$f"
            bad=$((bad + 1))
        fi
    done

    if [ -e "$HOME/.aerospace.toml" ] || [ -L "$HOME/.aerospace.toml" ]; then
        printf '  \033[31m\342\234\230\033[0m %s  \033[2m(shadows our aerospace config; run --fix)\033[0m\n' "~/.aerospace.toml"
        bad=$((bad + 1))
    fi

    if [ "$bad" -eq 0 ] && [ "$stale" -eq 0 ]; then
        ok "all $total symlinks OK"
        return 0
    fi
    case "$mode" in
        check)
            fail "$bad to fix, $stale stale"
            return 1
            ;;
        fix)
            _sl_placeholders
            _sl_repair "${bad_idx[@]}"
            _sl_remove_stale
            _sl_shadows
            _sl_gitconfig_migrate
            return 0
            ;;
        *)
            if [ -t 0 ]; then
                printf '\n  Fix %d link(s) and remove %d stale? [y/N] ' "$bad" "$stale"
                read -r ans
                case "$ans" in
                    y|Y|yes|YES) _sl_placeholders; _sl_repair "${bad_idx[@]}"; _sl_remove_stale; _sl_gitconfig_migrate; return 0 ;;
                esac
            else
                warn "not a terminal — re-run with --fix to repair"
            fi
            return 1
            ;;
    esac
}

ensure_sym_links() {
    _sl_build_manifest
    local i st
    local -a bad=()
    for i in "${!MAN_TARGET[@]}"; do
        st="$(_sl_state "${MAN_TARGET[$i]}" "${MAN_SOURCE[$i]}")"
        [ "$st" = OK ] || bad+=("$i")
    done
    if [ "${#bad[@]}" -eq 0 ]; then
        ok "dotfile symlinks already correct"
    else
        _sl_repair "${bad[@]}"
    fi
    _sl_placeholders
    _sl_remove_stale
    _sl_shadows
    _sl_gitconfig_migrate
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    case "${1:-validate}" in
        validate|"")   validate_sym_links prompt ;;
        --check|check) validate_sym_links check ;;
        --fix|fix)     validate_sym_links fix ;;
        -h|--help|help) _sl_usage; exit 0 ;;
        *) printf 'Unknown option: %s\n\n' "$1" >&2; _sl_usage >&2; exit 2 ;;
    esac
fi
