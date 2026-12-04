#!/usr/bin/env bash
#
# agent-tabs.sh sync | focus | startup | toggle   (focus = sync; kept for the manifest)
# agent-tabs.sh statusline   Claude Code statusLine hook: saves live model/effort/context per session & updates pane border
#
# Every tab with an agent gets "<status> <agent> " in front of its label; the
# prefix is stripped and re-applied on each sync, so a manual rename keeps
# its name and a tab whose agent exits goes back to plain. A label that is
# just a number counts as the default one and follows the tab's position
# in its workspace and is named "<space>_<n>" (dotfiles_1, dotfiles_2 … no gaps,
# renumbered on close/move, renamed with the space).
# A tab without an agent gets the icon of its foreground process instead
# (proc.nvim, proc.zsh ... in DEFAULT_ICONS; proc.default for unknown ones).
# Status glyphs are herdr's own (status_indicators = "symbols"); agent icons
# are Nerd Font glyphs (a full cell, bigger than plain Unicode symbols),
# except opencode: ⬓ is its logo (a frame, bottom half filled).
#
# Each agent pane also gets the pane tokens $tab_name = the tab's plain label
# and $agent_icon = its agent's glyph, so the sidebar's agent rows show the
# label without the prefix and an icon in place of the agent's name
# (config.toml [ui.sidebar.agents] rows; colors per agent there), plus $ws =
# the workspace name padded to the longest agent workspace name (capped at
# WS_WIDTH, longer names end in …) so the tab column lines up. herdr trims
# token whitespace, so the padding is U+2800 (braille blank), not spaces.
#
# label.<agent> = glyph used in the tab label only (notifications quote the label,
# and the system font has no Nerd Font glyphs -> "?" box); $agent_icon keeps <agent>.
# Glyph overrides: $HERDR_PLUGIN_CONFIG_DIR/icons.conf, lines like
#   claude = ✻
#   status.working = ●
# State ($HERDR_PLUGIN_STATE_DIR): off = indicators turned off;
# meta/PANE_ID = last sidebar tokens; border/PANE_ID = last pane border label;
# title/PANE_ID = last terminal title; sessions/SESSION_ID = live Claude statusLine data.

set -euo pipefail
# handler timing -> herdr/herdr-prof.sh (no-op if missing); not for `statusline`, which runs on every Claude update
# shellcheck source=../prof.sh
[ "${1:-}" = statusline ] && prof_end() { :; } ||
    source "$HOME/.dotfiles/herdr/plugins/prof.sh" 2>/dev/null || prof_end() { :; }

herdr="${HERDR_BIN_PATH:-herdr}"
# same folder herdr gives the plugin, so `statusline` (run by Claude Code, outside the plugin) finds it
state="${HERDR_PLUGIN_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/herdr/plugins/local.agent-tabs}"
config="${HERDR_PLUGIN_CONFIG_DIR:-$HOME/.config/herdr/plugins/config/local.agent-tabs}"
mkdir -p "$state/meta" "$state/sessions" "$state/border" "$state/title" "$state/agy"

# widest $ws: sidebar_width 26 minus "○ 󰛄 · " and " · N"
WS_WIDTH=13

DEFAULT_ICONS='{
  "status.blocked": "×", "status.working": "◐", "status.done": "✓",
  "status.idle": "○",
  "claude": "󰛄",
  "label.claude": "✻",
  "opencode": "⬓",
  "devin": "󰚩",
  "codex": "󰙴",
  "copilot": "󰊤",
  "cursor": "󰆍",
  "agent.default": "󰧑",
  "proc.nvim": "",
  "proc.vim": "",
  "proc.zsh": "",
  "proc.bash": "",
  "proc.fish": "",
  "proc.sh": "",
  "proc.lazygit": "",
  "proc.git": "",
  "proc.ssh": "󰣀",
  "proc.htop": "",
  "proc.btop": "",
  "proc.node": "",
  "proc.python": "",
  "proc.python3": "",
  "proc.default": ""
}'

# A tab switch sends several events at once. Only one run works at a time;
# an event that finds one running leaves a pending mark and exits, and the
# running one goes round again for all of them, so a burst costs two runs at
# most instead of a queue of one per event. The lock is a symlink to the
# holder's pid: a run that was killed holding it (pid gone) gets taken over.
lock="$state/.lock-pid"
take_lock() {
    local pid
    ln -s "$$" "$lock" 2>/dev/null && return 0
    pid="$(readlink "$lock" 2>/dev/null)" || return 1
    kill -0 "$pid" 2>/dev/null && return 1
    rm -f "$lock"
    ln -s "$$" "$lock" 2>/dev/null
}

icons_user() {
    if [ -f "$config/icons.conf" ]; then
        jq -R -s '
            split("\n") | map(select(test("^\\s*[^#\\s]")) | capture("^\\s*(?<k>[^=\\s]+)\\s*=\\s*(?<v>.*?)\\s*$"))
            | map({(.k): .v}) | add // {}' "$config/icons.conf"
    else
        echo '{}'
    fi
}

# {"PANE_ID": "process"} for the non-agent panes: the foreground process
# group leader (process-info also lists children, e.g. nvim's language servers).
# process-info is one CLI round trip per pane (~65 ms each on the work Mac,
# 48 panes = 3 s), and herdr has no batch form, so only these are asked: the
# focused tab's panes and panes not in the cache ($state/procs.json, from
# earlier runs). The rest keep their cached process; it changes only when
# you run something in that pane, and you see it the next time you focus it.
# `procs PANES 1` asks every pane (startup, toggle, no cache yet).
procs() {
    local id cache=/dev/null
    [ "${2:-}" != 1 ] && [ -s "$state/procs.json" ] && cache="$state/procs.json"
    jq -r --slurpfile cache "$cache" '
        ($cache[0] // null) as $c
        | ([.result.panes[]? | select(.focused)][0].tab_id) as $ft
        | .result.panes[]? | select(.agent | not) | .pane_id as $id
        | select($c == null or .tab_id == $ft or ($c | has($id) | not)) | $id' <<<"$1" |
        while read -r id; do
            printf '%s\t' "$id"
            "$herdr" pane process-info --pane "$id" 2>/dev/null || echo null
        done |
        jq -R -n --slurpfile cache "$cache" --argjson p "$1" '
            [$p.result.panes[]? | select(.agent | not) | .pane_id] as $live
            # cached entries for panes that still exist and still have no agent
            | (($cache[0] // {}) | with_entries(select(.key as $k | $live | index($k))))
            # "" = asked, no process found: cached too, so it is not re-asked every run
            + ([inputs | select(. != "") | split("\t") as [$id, $json]
                | ($json | fromjson? // null | .result.process_info) as $pi
                | {($id): (if $pi == null then ""
                           else ($pi.foreground_process_group_id as $g | $pi.foreground_processes
                                 | (map(select(.pid == $g))[0] // .[0]).name // "") end)}]
               | add // {})'
}

# "tab<TAB>TAB_ID<TAB>NEW_LABEL" for every tab whose label must change,
# "meta<TAB>PANE_ID<TAB>PLAIN_LABEL<TAB>AGENT_ICON<TAB>PADDED_WS<TAB>AGENT<TAB>SESSION<TAB>TITLE" for every agent pane
plan() {
    local p procs
    p="$("$herdr" pane list 2>/dev/null || echo '{}')"
    procs="$(procs "$p" "$2")"
    printf '%s' "$procs" >"$state/procs.json.$$" && mv -f "$state/procs.json.$$" "$state/procs.json"
    jq -rn \
        --argjson d "$DEFAULT_ICONS" \
        --argjson u "$(icons_user)" \
        --argjson t "$("$herdr" tab list 2>/dev/null || echo '{}')" \
        --argjson p "$p" \
        --argjson procs "$procs" \
        --argjson w "$("$herdr" workspace list 2>/dev/null || echo '{}')" \
        --argjson wsw "$WS_WIDTH" \
        --arg off "$1" '
        def ws($n): if length > $n then .[:$n - 1] + "…" else . end;
        def esc: gsub("(?<c>[\\\\^$.|?*+()\\[\\]{}])"; "\\\(.c)");
        ($d + $u) as $icons
        # + the glyphs of earlier versions, so old prefixes get cleaned up
        | ("⚡▲✓○✻⌬◈❂◉▸◎◆π✦◐◑☿◇󰅩" | split("")) as $old
        | ([$icons[], $old[]] | map(select(. != "") | esc) | unique | join("|")) as $any
        | {blocked: 0, done: 1, working: 2, idle: 3} as $rank
        | ($p.result.panes // []) as $panes
        | ($t.result.tabs // []) as $tabs
        | ($w.result.workspaces // [] | map({(.workspace_id): .label}) | add // {}) as $wsname
        | ([$panes[] | select(.agent) | $wsname[.workspace_id] // "" | length] | max // 0
           | [., $wsw] | min) as $width
        # position within its workspace (list order = cmd+N order); herdr'"'"'s
        # own .number is a creation counter that keeps gaps after moves/closes
        | (reduce $tabs[] as $x ({n: {}, pos: {}};
             .n[$x.workspace_id] += 1 | .pos[$x.tab_id] = .n[$x.workspace_id]) | .pos) as $pos
        | ($tabs[] as $tab
        | ($tab.label | sub("^((" + $any + ")+ )+"; "")) as $base
        # default label = "<space>_<position>" (dotfiles_3); a bare number or any
        # "<name>_<number>" (also an old space name after a rename) counts as default
        | ($wsname[$tab.workspace_id] // "") as $wsn
        | ($base | test("^[0-9]+$") or test("^.+_[0-9]+$")) as $auto
        | ($pos[$tab.tab_id] | tostring) as $num
        | (if $auto then (if $wsn == "" then $num else $wsn + "_" + $num end) else $base end) as $base
        | (if $auto then $num else $base end) as $short
        | [$panes[] | select(.tab_id == $tab.tab_id and .agent)] as $agents
        | ($agents | sort_by($rank[.agent_status] // 4) | first // null) as $pane
        # tab without an agent: icon of the foreground process (focused pane first)
        | ([$panes[] | select(.tab_id == $tab.tab_id)] | sort_by(.focused | not) | first // null) as $np
        | (if $np == null then "" else $procs[$np.pane_id] // "" end) as $proc
        | (if $off == "1" then ""
           elif $pane == null then
             ($icons["proc." + $proc] // $icons["proc.default"] // "")
           else [($icons["status." + ($tab.agent_status // "")] // ""),
                 ($icons["label." + $pane.agent] // $icons[$pane.agent] // $icons["agent.default"] // "")]
                | map(select(. != "")) | join(" ")
           end) as $prefix
        | (if $prefix == "" then $base else $prefix + " " + $base end) as $label
        | (if $label != $tab.label then "tab\t\($tab.tab_id)\t\($label)" else empty end),
          ($agents[] | "meta\t\(.pane_id)\t\($short)\t\($icons[.agent] // $icons["agent.default"])\t\($wsname[.workspace_id] // "" | ws($width))\t\(.agent)\t\(if .agent == "claude" then .agent_session.value // "-" else "-" end)\t\(.terminal_title_stripped // "" | gsub("\t"; " ") | if . == "" then "-" else . end)"))'
}

# normalize_model RAW -> "opus 5.5"
normalize_model() {
    sed -E 's/^claude-//; s/\[[^]]*\]$//; s/-[0-9]{8}$//; s/-([0-9]+)-([0-9]+)$/ \1.\2/; s/-([0-9]+)$/ \1/' <<<"$1"
}

# format_border AGENT MODEL EFFORT USAGE_SHORT TITLE -> pane top-border label
format_border() {
    local agent="$1" model="$2" effort="$3" usage="$4" title="$5" parts=()
    [ "$title" = "-" ] && title=""
    ((${#title} > 80)) && title="${title:0:79}…"
    if [ -n "$model" ]; then
        parts+=("$model")
        [ -n "$effort" ] && parts+=("$effort")
        [ -n "$usage" ] && parts+=("$usage")
    else
        parts+=("$agent")
    fi
    [ -n "$title" ] && [ "$title" != "$agent" ] && parts+=("$title")
    local out="" p
    for p in "${parts[@]}"; do out="${out:+$out · }$p"; done
    printf '%s' "$out"
}

# agy_info PANE_ID -> "<model>\x1f<effort>" from agy's visible footer ("auto · Gemini 4 Neon · medium").
agy_info() {
    local id="$1" raw line right model="" effort=""
    raw="$("$herdr" pane read "$id" --source visible --lines 3 2>/dev/null || true)"
    line="$(awk 'NF { last = $0 } END { print last }' <<<"$raw")"
    right="$(sed -E 's/^.*  +//; s/[[:space:]]+$//' <<<"$line")"
    if [[ "$right" == *" · "* ]]; then
        local last_seg="${right##* · }" rest="${right% · *}"
        case "$(tr '[:upper:]' '[:lower:]' <<<"$last_seg")" in
            low | medium | high | max | minimal | none)
                effort="$last_seg"
                model="${rest##* · }"
                ;;
            *)
                model="$last_seg"
                ;;
        esac
    fi
    if [ -n "$model" ]; then
        printf '%s\x1f%s' "$model" "$effort" >"$state/agy/$id"
        printf '%s\x1f%s' "$model" "$effort"
    elif [ -s "$state/agy/$id" ]; then
        cat "$state/agy/$id"
    fi
}

# session_info SESSION_ID -> "<model>\x1f<effort>\x1f<usage_short>\x1f<usage_full>" for a claude session.
# Prefers live telemetry saved by `statusline`; falls back to transcript + settings.json.
session_info() {
    local f tail model usage_short usage_full effort
    if [ -s "$state/sessions/$1" ]; then
        cat "$state/sessions/$1"
        return 0
    fi
    f="$(compgen -G "$HOME/.claude/projects/*/$1.jsonl" | head -1)"
    [ -n "$f" ] || return 0
    tail="$(tail -c 200000 "$f")"
    model="$(grep -o '"model":"[^"]*"' <<<"$tail" | tail -1 | cut -d'"' -f4)"
    usage_full="$(grep -o '"usage":{[^}]*' <<<"$tail" | tail -1 | awk -F'[:,]' '
        function k(n) { return n >= 1000 ? sprintf("%.0fk", n / 1000) : n }
        { for (i = 1; i < NF; i++) {
            if ($i ~ /"input_tokens"/) a = $(i + 1)
            if ($i ~ /cache_creation_input_tokens/) c = $(i + 1)
            if ($i ~ /cache_read_input_tokens/) r = $(i + 1) }
          printf "%s tok / %s cached", k(a + c + r), k(r) }')"
    usage_short="${usage_full%% tok*}"
    effort="$(jq -r --arg m "$model" '.modelSettings[$m].effortLevel // .effortLevel // empty' \
        "$HOME/.claude/settings.json" 2>/dev/null || true)"
    model="$(normalize_model "$model")"
    printf '%s\x1f%s\x1f%s\x1f%s' "$model" "$effort" "$usage_short" "$usage_full"
}

# statusline: Claude Code statusLine command (reads JSON on stdin, prints nothing).
# Saves live model/effort/context per session and updates the current herdr pane's top border.
statusline() {
    local payload parsed sid raw_model model effort usage_short usage_full title border last
    payload="$(cat)"
    [ -n "$payload" ] || return 0
    parsed="$(jq -r '
        def fmt_k(n):
            if n >= 1000000 then (((n / 100000) | round / 10) | tostring | sub("\\.0$"; "")) + "M"
            elif n >= 1000 then (((n / 1000) | round) | tostring) + "k"
            else (n | tostring) end;
        (.session_id // "") as $sid
        | (.model.id // .model.display_name // "") as $m
        | (.effort.level // .effort_level // (if (.effort | type) == "string" then .effort else "" end) // .reasoning_effort // "") as $eff
        | (.context_window // {}) as $cw
        | ($cw.context_window_size // 0) as $sz
        | ($cw.used_percentage // null) as $pct
        | ($cw.current_usage // null) as $cu
        | (if ($cu | type) == "object" then (($cu.input_tokens // 0) + ($cu.cache_creation_input_tokens // 0) + ($cu.cache_read_input_tokens // 0)) else 0 end) as $cur
        | (if ($cu | type) == "object" then ($cu.cache_read_input_tokens // 0) else 0 end) as $cached
        | (if $cur > 0 then $cur
           elif ($pct != null and $sz > 0) then (($pct * $sz / 100) | round)
           else ($cw.total_input_tokens // 0) end) as $used
        | (if $pct != null then ($pct | round)
           elif ($used > 0 and $sz > 0) then (($used * 100 / $sz) | round)
           else null end) as $pct_i
        | (if ($used > 0 and $sz > 0 and $pct_i != null) then "\(fmt_k($used))/\(fmt_k($sz)) (\($pct_i)%)"
           elif ($used > 0 and $sz > 0) then "\(fmt_k($used))/\(fmt_k($sz))"
           elif $used > 0 then "\(fmt_k($used))"
           else "" end) as $us
        | (if ($used > 0 and $sz > 0 and $cached > 0) then "\(fmt_k($used))/\(fmt_k($sz)) · \(fmt_k($cached)) cached"
           elif ($used > 0 and $sz > 0 and $pct_i != null) then "\(fmt_k($used))/\(fmt_k($sz)) (\($pct_i)%)"
           elif ($used > 0 and $cached > 0) then "\(fmt_k($used)) tok / \(fmt_k($cached)) cached"
           elif $used > 0 then "\(fmt_k($used)) tok"
           else "" end) as $uf
        | "\($sid)\u001f\($m)\u001f\($eff)\u001f\($us)\u001f\($uf)"
    ' <<<"$payload" 2>/dev/null)" || return 0
    IFS=$'\x1f' read -r sid raw_model effort usage_short usage_full <<<"$parsed"
    if [ -z "$effort" ] && [ -n "$raw_model" ]; then
        effort="$(jq -r --arg m "$raw_model" '.modelSettings[$m].effortLevel // .effortLevel // empty' \
            "$HOME/.claude/settings.json" 2>/dev/null || true)"
    fi
    model="$(normalize_model "$raw_model")"
    if [ -n "$sid" ]; then
        printf '%s\x1f%s\x1f%s\x1f%s' "$model" "$effort" "$usage_short" "$usage_full" >"$state/sessions/$sid.$$" \
            && mv -f "$state/sessions/$sid.$$" "$state/sessions/$sid"
    fi
    if [ -n "${HERDR_PANE_ID:-}" ] && [ ! -e "$state/off" ]; then
        title=""
        IFS= read -r title 2>/dev/null <"$state/title/$HERDR_PANE_ID" || true
        border="$(format_border claude "$model" "$effort" "$usage_short" "$title")"
        last=""
        IFS= read -r last 2>/dev/null <"$state/border/$HERDR_PANE_ID" || true
        if [ -n "$border" ] && [ "$border" != "$last" ]; then
            "$herdr" pane rename "$HERDR_PANE_ID" "$border" >/dev/null 2>&1 \
                && printf '%s' "$border" >"$state/border/$HERDR_PANE_ID" || true
        fi
    fi
}

# sync [1]: 1 = ask every pane for its process (see procs)
sync() {
    local off=0 kind id label icon ws agent sess title effort model usage_short usage_full info seen=" " last border
    [ -e "$state/off" ] && off=1
    while IFS=$'\t' read -r kind id label icon ws agent sess title; do
        case "$kind" in
            tab) "$herdr" tab rename "$id" "$label" >/dev/null 2>&1 || true ;;
            meta)
                seen+="$id "
                effort="" model="" usage_short="" usage_full=""
                if [ "$agent" = claude ] && [ "${sess:--}" != "-" ]; then
                    info="$(session_info "$sess")"
                    IFS=$'\x1f' read -r model effort usage_short usage_full <<<"$info"
                elif [ "$agent" = agy ]; then
                    info="$(agy_info "$id")"
                    IFS=$'\x1f' read -r model effort <<<"$info"
                fi
                [ "${title:--}" = "-" ] && title=""
                printf '%s' "$title" >"$state/title/$id"
                if [ "$off" = 1 ]; then
                    if [ -e "$state/border/$id" ]; then
                        "$herdr" pane rename "$id" --clear >/dev/null 2>&1 || true
                        rm -f "$state/border/$id"
                    fi
                else
                    border="$(format_border "$agent" "$model" "$effort" "$usage_short" "$title")"
                    last=""
                    IFS= read -r last 2>/dev/null <"$state/border/$id" || true
                    if [ -n "$border" ] && [ "$border" != "$last" ]; then
                        "$herdr" pane rename "$id" "$border" >/dev/null 2>&1 \
                            && printf '%s' "$border" >"$state/border/$id" || true
                    fi
                fi
                # builtin read, not $(cat): this runs for every agent pane on every focus
                last=""
                IFS= read -r last 2>/dev/null <"$state/meta/$id" || true
                [ "$last" = "$label $icon $ws $model $effort $usage_full" ] && continue
                # pane id first: herdr 0.9 rejects options before it
                "$herdr" pane report-metadata "$id" --source agent-tabs \
                    --token "tab_name=$label" --token "agent_icon=$icon" --token "ws=$ws" --token "effort=$effort" --token "model=$model" --token "usage=$usage_full" \
                    >/dev/null 2>&1 && printf '%s' "$label $icon $ws $model $effort $usage_full" >"$state/meta/$id"
                ;;
        esac
    done < <(plan "$off" "${1:-}")
    # forget panes that are gone or no longer run an agent
    for f in "$state/meta"/*; do
        [ -e "$f" ] || continue
        [[ $seen == *" ${f##*/} "* ]] || rm -f "$f"
    done
    for f in "$state/border"/*; do
        [ -e "$f" ] || continue
        if [[ $seen != *" ${f##*/} "* ]]; then
            "$herdr" pane rename "${f##*/}" --clear >/dev/null 2>&1 || true
            rm -f "$f" "$state/title/${f##*/}" "$state/agy/${f##*/}"
        fi
    done
}

[ "${1:-}" = statusline ] && { statusline; exit 0; }

# pending marks: .pending-full (every pane's process asked) wins over .pending
mode="${1:-sync}"
case "$mode" in
    startup | toggle) : >"$state/.pending-full" ;;
    *) : >"$state/.pending" ;;
esac
case "$mode" in
    # a server start drops pane metadata and border labels: report every pane again
    startup) rm -f "$state/meta"/* "$state/border"/* ;;
    toggle) if [ -e "$state/off" ]; then rm -f "$state/off"; else : >"$state/off"; fi ;;
esac

trap 'prof_end' EXIT
while take_lock; do
    trap 'rm -f "$lock"; prof_end' EXIT
    while :; do
        if [ -e "$state/.pending-full" ]; then
            rm -f "$state/.pending-full" "$state/.pending"
            sync 1
        elif [ -e "$state/.pending" ]; then
            rm -f "$state/.pending"
            sync
        else
            break
        fi
    done
    rm -f "$lock"
    trap 'prof_end' EXIT
    # an event that came in after the last check but before the lock was
    # dropped found it held and left only its mark: go round for it
    [ -e "$state/.pending-full" ] || [ -e "$state/.pending" ] || break
done
