#!/usr/bin/env bash
# reload-shells.sh: reload every idle zsh/bash pane across all Rex sessions.
#   reload-shells.sh           re-source ~/.zprofile+~/.zshrc in idle zsh panes, ~/.bash_profile in idle bash panes
#   reload-shells.sh --to-zsh  also `exec zsh -l` in idle bash panes (upgrades open Rex panes to Zsh)
#   reload-shells.sh --dry-run (-n)  show which panes would be reloaded vs skipped without sending anything
# Panes running a foreground program (nvim, claude, ssh, ...) are always skipped.
set -euo pipefail

DRY=0
TO_ZSH=0
for arg in "$@"; do
    case "$arg" in
        -n|--dry-run) DRY=1 ;;
        --to-zsh) TO_ZSH=1 ;;
        -h|--help) sed -n '2,6p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "usage: reload-shells.sh [-n|--dry-run] [--to-zsh]" >&2; exit 2 ;;
    esac
done

command -v rex >/dev/null || { echo "reload-shells: rex not on PATH" >&2; exit 1; }
command -v jq >/dev/null || { echo "reload-shells: jq not on PATH" >&2; exit 1; }

reloaded=0
skipped=0

while IFS=$'\t' read -r sid slabel; do
    [[ -n "$sid" ]] || continue
    while IFS=$'\t' read -r bid blabel; do
        [[ -n "$bid" ]] || continue
        # Skip the caller's own pane (the wrapper function reloads the current shell directly)
        if [[ -n "${REX_BLOCK:-}" && "$bid" == "$REX_BLOCK" ]]; then
            continue
        fi

        proc=$(rex block call -s "$sid" -b "$bid" process '{}' 2>/dev/null) || continue
        fg=$(jq -r '(.foreground.name // .foreground.argv0 // "") | sub("^-"; "")' <<<"$proc")
        # Also verify no child process is busy if foreground != child
        case "$fg" in
            zsh)
                cmd='source ~/.zprofile && source ~/.zshrc'
                ;;
            bash)
                if ((TO_ZSH)); then
                    cmd='exec zsh -l'
                else
                    cmd='source ~/.bash_profile'
                fi
                ;;
            *)
                printf '  skip   %-24s %-16s (running: %s)\n' "$slabel" "$blabel" "${fg:-unknown}"
                skipped=$((skipped + 1))
                continue
                ;;
        esac

        if ((DRY)); then
            printf '  would  %-24s %-16s [%s] -> %s\n' "$slabel" "$blabel" "$fg" "$cmd"
        else
            rex send -s "$sid" -b "$bid" "$cmd" >/dev/null
            rex send-key -s "$sid" -b "$bid" enter >/dev/null
            printf '  reload %-24s %-16s [%s] -> %s\n' "$slabel" "$blabel" "$fg" "$cmd"
        fi
        reloaded=$((reloaded + 1))
    done < <(rex block ls -s "$sid" --json 2>/dev/null | jq -r '.blocks[] | select(.flavor == "com.superlogical.terminal.shell") | [.block_id, (.label // "pane")] | @tsv')
done < <(rex ls --json | jq -r '.sessions[] | [.session_id, (.label // .session_id)] | @tsv')

if ((DRY)); then
    printf 'dry-run: %d idle shell pane(s) would reload, %d busy pane(s) skipped\n' "$reloaded" "$skipped"
else
    printf 'done: %d pane(s) reloaded, %d busy pane(s) skipped\n' "$reloaded" "$skipped"
fi
