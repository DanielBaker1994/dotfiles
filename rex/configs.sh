#!/usr/bin/env bash
# configs.sh: the DanielConfigs session (sesh/sesh.toml): tab 1 = every config + log, then one tab per app: config in nvim over its live log.
#   configs.sh | --tail APP | --preview KIND PATH      paths come from ~/.dotfiles/configs.toml (`setup.sh configs --raw`)
set -uo pipefail
export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH:$HOME/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS"
self="$HOME/.dotfiles/rex/configs.sh"
raw() { "$HOME/.dotfiles/setup.sh" configs --raw; }   # APP|KIND|PATH of the files that exist, installed apps only
paths() { raw | awk -F'|' -v a="$1" -v k="$2" '$1 == a && index(k, $2) { print $3 }'; }

# follow APP's logs; restarted when the list changes (bansho starts a new folder every day)
follow() {
    local now="" new pid="" files=()
    trap '[ -n "$pid" ] && kill "$pid" 2>/dev/null' EXIT
    while :; do
        new=$(paths "$1" logs)
        if [ "$new" != "$now" ]; then
            [ -n "$pid" ] && kill "$pid" 2>/dev/null
            now=$new pid="" files=()
            while IFS= read -r f; do [ -n "$f" ] && files+=("$f"); done <<<"$now"
            ((${#files[@]})) && { tail -n 40 -F "${files[@]}" & pid=$!; }
        fi
        [ -n "$now" ] || printf '\rno log written yet'
        sleep 60
    done
}

preview() {
    case $1 in
        secret) echo "holds a token or password: not shown here, enter opens it" ;;
        logs) tail -n 200 "$2" ;;
        *) bat --style=plain --color=always "$2" 2>/dev/null || cat "$2" ;;
    esac
}

tabs() {
    local app block have confs=() f
    have=$(rex api call session.view "{\"session_id\":\"$1\"}" | jq -r '.windows[].label')
    while IFS= read -r app; do
        grep -qE "(^| )$app\$" <<<"$have" && continue
        confs=(); while IFS= read -r f; do [ -n "$f" ] && confs+=("$f"); done < <(paths "$app" "config optional")
        if ((${#confs[@]})); then
            block=$(rex window new -s "$1" "$app" --focus=false --json -- nvim -p "${confs[@]}" | jq -r '.block_ids[0] // empty')
            [ -n "$block" ] && rex split -s "$1" -b "$block" --split=below --ratio 40 --focus=false -- "$self" --tail "$app" >/dev/null
        else rex window new -s "$1" "$app" --focus=false -- "$self" --tail "$app" >/dev/null; fi
    done < <(raw | cut -d'|' -f1 | uniq)
}

overview() {
    local pick kind path
    while pick=$(raw | awk -F'|' -v H="$HOME" '{ p = $3; if (index(p, H) == 1) p = "~" substr(p, length(H) + 1); printf "%s\t%s\t%-16s %-9s %s\n", $2, $3, $1, $2, p }' |
        FZF_DEFAULT_OPTS='' FZF_DEFAULT_OPTS_FILE=/dev/null fzf --layout=reverse --delimiter=$'\t' --with-nth=3 --tiebreak=index --prompt='❯ ' \
            --border=top --border-label='   Configs + Logs ' --border-label-pos=2 --color=label:bold --header='⏎ open' \
            --preview "'$self' --preview {1} {2}" --preview-window=down,55%,wrap --bind 'ctrl-n:down,ctrl-p:up'); do
        kind=$(cut -f1 <<<"$pick") path=$(cut -f2 <<<"$pick")
        if [ "$kind" = logs ]; then less +G "$path"; else nvim "$path"; fi
    done
}

case "${1:-}" in
    --tail) follow "$2" ;;
    --preview) preview "$2" "$3" ;;
    *) sid=$(rex whoami --json | jq -r '.. | .session_id? // empty' | head -1); tabs "$sid"; overview ;;
esac
