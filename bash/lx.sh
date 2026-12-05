#!/usr/bin/env bash
# lx: Raycast-style terminal launcher (Ghostty floating popup + fzf pickers).
#   lx [menu|popup|tabs|marks|hist|ssh|clip|timer|help]

# Paths (CONVENTIONS.md: state under ~/Library/Application Support/lx, custom hosts in ~/external)
_lx_state_dir() {
    printf '%s' "${LX_STATE_DIR:-$HOME/Library/Application Support/lx}"
}

_lx_clip_file() {
    printf '%s/clip.log' "$(_lx_state_dir)"
}

_lx_ssh_hosts_file() {
    printf '%s' "${LX_SSH_HOSTS:-$HOME/external/ssh-hosts.txt}"
}

# ---- clipboard log helpers ----

_lx_encode() {
    local s="$1"
    s="${s//\\/\\\\}"
    s="${s//$'\t'/\\t}"
    s="${s//$'\n'/\\n}"
    s="${s//$'\r'/\\r}"
    printf '%s' "$s"
}

_lx_decode() {
    perl -0777 -pe 's/\\([\\tnr])/$1 eq "t" ? "\t" : $1 eq "n" ? "\n" : $1 eq "r" ? "\r" : "\\"/ge'
}

# Record a terminal copy in clip.log.
#   lx_clip_log SOURCE [TEXT]   (reads stdin when TEXT is omitted)
lx_clip_log() {
    local src="${1:-clip}" text
    if (($# >= 2)); then
        text="$2"
    else
        text=$(cat)
    fi
    ((${#text} == 0 || ${#text} > 16384)) && return 0

    local dir file ts enc lines tmp
    dir=$(_lx_state_dir)
    file="$dir/clip.log"
    mkdir -p "$dir" 2>/dev/null || return 0
    ts=$(date '+%F %T')
    enc=$(_lx_encode "$text")
    printf '%s\t%s\t%s\n' "$ts" "$src" "$enc" >>"$file" 2>/dev/null || return 0

    # Keep the log bounded without trimming on every single write.
    lines=$(wc -l <"$file" 2>/dev/null || echo 0)
    if ((lines > 600)); then
        tmp=$(mktemp "$dir/clip.XXXXXX" 2>/dev/null) || return 0
        if tail -n 500 "$file" >"$tmp" 2>/dev/null; then
            mv -f "$tmp" "$file" 2>/dev/null || rm -f "$tmp"
        else
            rm -f "$tmp"
        fi
    fi
}

_lx_copy() {
    local src="$1" text="$2"
    printf '%s' "$text" | command pbcopy
    lx_clip_log "$src" "$text"
}

# ---- Chrome: open tabs ----

_lx_chrome_tabs_list() {
    osascript -l JavaScript <<'JXA'
const app = Application("Google Chrome");
if (!app.running()) {
    ObjC.import("stdlib");
    $.exit(2);
}
const wins = app.windows();
const out = [];
for (let wi = 0; wi < wins.length; wi++) {
    const tabs = wins[wi].tabs();
    for (let ti = 0; ti < tabs.length; ti++) {
        const t = tabs[ti];
        const title = String(t.title() || "").replace(/[\t\r\n]+/g, " ");
        const url = String(t.url() || "").replace(/[\t\r\n]+/g, " ");
        out.push(`${wi + 1}\t${ti + 1}\t${title}\t${url}`);
    }
}
out.join("\n");
JXA
}

_lx_chrome_tab_focus() {
    local wi="$1" ti="$2"
    osascript -l JavaScript - "$wi" "$ti" <<'JXA' >/dev/null
function run(argv) {
    const wi = parseInt(argv[0], 10) - 1;
    const ti = parseInt(argv[1], 10);
    const app = Application("Google Chrome");
    const win = app.windows[wi];
    win.activeTabIndex = ti;
    win.index = 1;
    app.activate();
}
JXA
}

_lx_chrome_tabs_close() {
    # Expects pairs "wi:ti" as arguments; closes in reverse order per window.
    osascript -l JavaScript - "$@" <<'JXA' >/dev/null
function run(argv) {
    const app = Application("Google Chrome");
    const items = argv.map(s => {
        const [w, t] = s.split(":").map(n => parseInt(n, 10));
        return { w, t };
    });
    items.sort((a, b) => (b.w - a.w) || (b.t - a.t));
    for (const { w, t } of items) {
        try {
            app.windows[w - 1].tabs[t - 1].close();
        } catch (e) {}
    }
}
JXA
}

_lx_tabs() {
    local list rc out key
    while true; do
        list=$(_lx_chrome_tabs_list 2>&1)
        rc=$?
        if ((rc == 2)); then
            echo "lx tabs: Google Chrome is not running." >&2
            return 1
        elif ((rc != 0)); then
            echo "lx tabs: failed to query Chrome ($list)" >&2
            echo "  Check: System Settings -> Privacy & Security -> Automation -> Ghostty -> Google Chrome" >&2
            return 1
        fi
        if [[ -z "$list" ]]; then
            echo "lx tabs: no open Chrome tabs." >&2
            return 0
        fi

        out=$(printf '%s\n' "$list" | fzf --multi --layout=reverse \
            --delimiter=$'\t' --with-nth=3,4 --nth=3,4 \
            --prompt='chrome tab> ' \
            --header='enter: focus   ctrl-x: close (tab: multi)   ctrl-y: copy URL' \
            --expect=ctrl-x,ctrl-y \
            --preview-window=down:4:wrap \
            --preview 'printf "Window %s · Tab %s\nTitle: %s\nURL:   %s\n" {1} {2} {3} {4}') || return 0

        key=$(sed -n '1p' <<<"$out")
        local -a rows=()
        mapfile -t rows < <(sed -n '2,$p' <<<"$out")
        ((${#rows[@]})) || return 0

        case "$key" in
            ctrl-x)
                local -a pairs=()
                local r wi ti
                for r in "${rows[@]}"; do
                    IFS=$'\t' read -r wi ti _ _ <<<"$r"
                    pairs+=("${wi}:${ti}")
                done
                _lx_chrome_tabs_close "${pairs[@]}"
                # Loop back so you can inspect/close more tabs immediately
                continue
                ;;
            ctrl-y)
                local urls="" r _w _t _title url
                for r in "${rows[@]}"; do
                    IFS=$'\t' read -r _w _t _title url <<<"$r"
                    urls+="${urls:+$'\n'}$url"
                done
                _lx_copy "chrome-tab" "$urls"
                echo "Copied URL to clipboard."
                LX_POPUP_HOLD=1
                return 0
                ;;
            *)
                local wi ti _title _url
                IFS=$'\t' read -r wi ti _title _url <<<"${rows[0]}"
                _lx_chrome_tab_focus "$wi" "$ti"
                return 0
                ;;
        esac
    done
}

# ---- Chrome: bookmarks ----

_lx_chrome_profile_files() {
    local filename="$1" base="$HOME/Library/Application Support/Google/Chrome"
    if [[ -n "${LX_CHROME_PROFILE:-}" ]]; then
        [[ -f "$base/$LX_CHROME_PROFILE/$filename" ]] && printf '%s\n' "$base/$LX_CHROME_PROFILE/$filename"
        return 0
    fi
    local f
    [[ -f "$base/Default/$filename" ]] && printf '%s\n' "$base/Default/$filename"
    for f in "$base"/Profile\ */"$filename"; do
        [[ -f "$f" ]] && printf '%s\n' "$f"
    done
}

_lx_marks() {
    local -a files=()
    mapfile -t files < <(_lx_chrome_profile_files "Bookmarks")
    if ((${#files[@]} == 0)); then
        echo "lx marks: no Chrome Bookmarks file found (set LX_CHROME_PROFILE if needed)." >&2
        return 1
    fi

    local multi=0
    ((${#files[@]} > 1)) && multi=1

    # shellcheck disable=SC2016  # $path, $next and $prefix are jq variables, not shell vars
    local jq_prog='
        def walk_bm($path):
            if .type == "url" then
                [($path | join(" / ")), (.name // "" | gsub("[\t\r\n]+"; " ")), (.url // "")] | @tsv
            elif .type == "folder" then
                ($path + [(.name // "")]) as $next | (.children // [])[] | walk_bm($next)
            else empty end;
        .roots | to_entries[] | .value | walk_bm($prefix)
    '

    local list="" f prof prefix_json
    for f in "${files[@]}"; do
        prof=$(basename "$(dirname "$f")")
        if ((multi)); then
            prefix_json=$(jq -nc --arg p "[$prof]" '[$p]')
        else
            prefix_json='[]'
        fi
        list+=$(jq -r --argjson prefix "$prefix_json" "$jq_prog" "$f" 2>/dev/null)
        list+=$'\n'
    done

    local out key row url
    out=$(printf '%s' "$list" | awk 'NF' | fzf --layout=reverse \
        --delimiter=$'\t' --with-nth=2,1 --nth=1,2,3 \
        --prompt='bookmark> ' \
        --header='enter: open in Chrome   ctrl-y: copy URL' \
        --expect=ctrl-y \
        --preview-window=down:4:wrap \
        --preview 'printf "Name:   %s\nFolder: %s\nURL:    %s\n" {2} {1} {3}') || return 0

    key=$(sed -n '1p' <<<"$out")
    row=$(sed -n '2p' <<<"$out")
    [[ -n "$row" ]] || return 0
    IFS=$'\t' read -r _ _ url <<<"$row"
    if [[ "$key" == ctrl-y ]]; then
        _lx_copy "bookmark" "$url"
        echo "Copied: $url"
        LX_POPUP_HOLD=1
    else
        open -a "Google Chrome" "$url"
    fi
}

# ---- Chrome: history ----

_lx_hist() {
    local -a files=()
    mapfile -t files < <(_lx_chrome_profile_files "History")
    if ((${#files[@]} == 0)); then
        echo "lx hist: no Chrome History database found (set LX_CHROME_PROFILE if needed)." >&2
        return 1
    fi

    # Pick Default if present (first in list), or most recently modified if multiple
    local db="${files[0]}" f
    if ((${#files[@]} > 1)) && [[ -z "${LX_CHROME_PROFILE:-}" ]]; then
        for f in "${files[@]}"; do
            [[ "$f" -nt "$db" ]] && db="$f"
        done
    fi

    local tmpdir
    tmpdir=$(mktemp -d) || return 1
    cp "$db" "$tmpdir/History" 2>/dev/null || { rm -rf "$tmpdir"; echo "lx hist: cannot read $db" >&2; return 1; }
    [[ -f "${db}-wal" ]] && cp "${db}-wal" "$tmpdir/History-wal" 2>/dev/null || true
    [[ -f "${db}-shm" ]] && cp "${db}-shm" "$tmpdir/History-shm" 2>/dev/null || true

    local sql="
        SELECT datetime(last_visit_time/1000000 - 11644473600, 'unixepoch', 'localtime'),
               replace(replace(replace(coalesce(nullif(title, ''), url), char(9), ' '), char(10), ' '), char(13), ' '),
               url
        FROM urls
        WHERE url != ''
        ORDER BY last_visit_time DESC
        LIMIT 10000;
    "

    local out key row url
    out=$(sqlite3 -init /dev/null -noheader -list -separator $'\t' "$tmpdir/History" "$sql" 2>/dev/null | fzf --layout=reverse --tiebreak=index \
        --delimiter=$'\t' --with-nth=1,2 --nth=1,2,3 \
        --prompt='chrome history> ' \
        --header='enter: open in Chrome   ctrl-y: copy URL' \
        --expect=ctrl-y \
        --preview-window=down:4:wrap \
        --preview 'printf "Visited: %s\nTitle:   %s\nURL:     %s\n" {1} {2} {3}')
    local rc=$?
    rm -rf "$tmpdir"
    ((rc == 0)) || return 0

    key=$(sed -n '1p' <<<"$out")
    row=$(sed -n '2p' <<<"$out")
    [[ -n "$row" ]] || return 0
    IFS=$'\t' read -r _ _ url <<<"$row"
    if [[ "$key" == ctrl-y ]]; then
        _lx_copy "chrome-hist" "$url"
        echo "Copied: $url"
        LX_POPUP_HOLD=1
    else
        open -a "Google Chrome" "$url"
    fi
}

# ---- SSH host picker (custom list + ~/.ssh/config + known_hosts) ----

_lx_ssh_ensure_custom_file() {
    local f
    f=$(_lx_ssh_hosts_file)
    if [[ ! -f "$f" ]]; then
        mkdir -p "$(dirname "$f")"
        cat >"$f" <<'EOF'
# Custom SSH hosts for `lx ssh` (one per line; optional `# note`).
# Examples:
#   root@10.0.0.100  # pve host
#   -p 2222 user@mybox  # non-standard port
EOF
    fi
    printf '%s' "$f"
}

_lx_ssh_hosts_collect() {
    local custom_file
    custom_file=$(_lx_ssh_hosts_file)
    local -A seen=()
    local line target note host

    # 1. Custom hand-maintained hosts (highest priority)
    if [[ -f "$custom_file" ]]; then
        while IFS= read -r line || [[ -n "$line" ]]; do
            [[ "$line" =~ ^[[:space:]]*($|#) ]] && continue
            note=""
            if [[ "$line" == *"#"* ]]; then
                note="${line#*#}"
                note="${note#"${note%%[![:space:]]*}"}"
                target="${line%%#*}"
            else
                target="$line"
            fi
            target="${target#"${target%%[![:space:]]*}"}"
            target="${target%"${target##*[![:space:]]}"}"
            [[ -n "$target" ]] || continue
            if [[ -z "${seen[$target]+x}" ]]; then
                seen["$target"]=1
                printf '%s\t%s\t%s\n' "$target" "custom" "$note"
            fi
        done <"$custom_file"
    fi

    # 2. ~/.ssh/config and ~/.ssh/config.d/*
    local -a cfg_files=()
    [[ -r "$HOME/.ssh/config" ]] && cfg_files+=("$HOME/.ssh/config")
    local cf
    for cf in "$HOME/.ssh/config.d/"*; do
        [[ -r "$cf" && -f "$cf" ]] && cfg_files+=("$cf")
    done
    if ((${#cfg_files[@]} > 0)); then
        while IFS= read -r host; do
            [[ -n "$host" ]] || continue
            if [[ -z "${seen[$host]+x}" ]]; then
                seen["$host"]=1
                printf '%s\t%s\t%s\n' "$host" "config" ""
            fi
        done < <(awk '
            tolower($1) == "host" {
                for (i = 2; i <= NF; i++) {
                    if ($i ~ /^#/) break
                    if ($i !~ /[*?!]/) print $i
                }
            }
        ' "${cfg_files[@]}" 2>/dev/null)
    fi

    # 3. ~/.ssh/known_hosts (unhashed entries)
    if [[ -r "$HOME/.ssh/known_hosts" ]]; then
        while IFS= read -r host; do
            [[ -n "$host" ]] || continue
            if [[ -z "${seen[$host]+x}" ]]; then
                seen["$host"]=1
                printf '%s\t%s\t%s\n' "$host" "known" ""
            fi
        done < <(awk '
            /^[[:space:]]*($|#|@|\|)/ { next }
            {
                n = split($1, hs, ",")
                for (i = 1; i <= n; i++) {
                    h = hs[i]
                    if (h == "" || h ~ /[*?!|]/) continue
                    print h
                }
            }
        ' "$HOME/.ssh/known_hosts" 2>/dev/null)
    fi
}

_lx_ssh_preview() {
    local target="$1" src="$2" note="${3-}"
    printf 'Target: %s  [%s]\n' "$target" "$src"
    [[ -n "$note" ]] && printf 'Note:   %s\n' "$note"
    printf '\n'

    # Derive the bare host for ssh -G / config lookup
    local lookup="$target"
    if [[ "$lookup" =~ ^\[([^]]+)\]:([0-9]+)$ ]]; then
        lookup="${BASH_REMATCH[1]}"
    elif [[ "$lookup" == *" "* ]]; then
        # Last token is usually [user@]host
        lookup="${lookup##* }"
    fi

    # Show matching Host stanza from ~/.ssh/config* when present
    local -a cfg_files=()
    [[ -r "$HOME/.ssh/config" ]] && cfg_files+=("$HOME/.ssh/config")
    local cf
    for cf in "$HOME/.ssh/config.d/"*; do
        [[ -r "$cf" && -f "$cf" ]] && cfg_files+=("$cf")
    done
    if ((${#cfg_files[@]} > 0)); then
        local stanza
        stanza=$(awk -v tgt="$lookup" '
            tolower($1) == "host" {
                matched = 0
                for (i = 2; i <= NF; i++) {
                    if ($i == tgt) { matched = 1; break }
                }
            }
            matched { print }
        ' "${cfg_files[@]}" 2>/dev/null)
        if [[ -n "$stanza" ]]; then
            printf '%s\n' "--- ssh config ---"
            if command -v bat >/dev/null 2>&1; then
                printf '%s\n' "$stanza" | bat --color=always --language ssh_config --style=plain --paging=never 2>/dev/null || printf '%s\n' "$stanza"
            else
                printf '%s\n' "$stanza"
            fi
            printf '\n'
        fi
    fi

    if command -v ssh >/dev/null 2>&1; then
        printf '%s\n' "--- resolved (ssh -G) ---"
        ssh -G "$lookup" 2>/dev/null | grep -E '^(hostname|user|port|identityfile|proxyjump) ' | head -n 12
    fi
}

_lx_ssh_connect() {
    local target="$1"
    if [[ "$target" =~ ^\[([^]]+)\]:([0-9]+)$ ]]; then
        ssh -p "${BASH_REMATCH[2]}" "${BASH_REMATCH[1]}"
    elif [[ "$target" == *" "* ]]; then
        local -a parts=()
        read -r -a parts <<<"$target"
        ssh "${parts[@]}"
    else
        ssh "$target"
    fi
}

_lx_ssh() {
    local self_path="${BASH_SOURCE[0]}"
    local list out key row target src note
    while true; do
        list=$(_lx_ssh_hosts_collect)
        if [[ -z "$list" ]]; then
            local f
            f=$(_lx_ssh_ensure_custom_file)
            echo "lx ssh: no hosts found in ~/.ssh/config, ~/.ssh/known_hosts, or $f."
            local ans
            read -rp "Add a host to $(printf '%s' "${f/#"$HOME"/\~}") now? [y/N] " ans
            [[ "$ans" == [yY]* ]] || return 0
            local new_host new_note
            read -rp "Host (e.g. root@10.0.0.100 or alias): " new_host
            [[ -n "$new_host" ]] || return 0
            read -rp "Note (optional): " new_note
            if [[ -n "$new_note" ]]; then
                printf '%s  # %s\n' "$new_host" "$new_note" >>"$f"
            else
                printf '%s\n' "$new_host" >>"$f"
            fi
            continue
        fi

        out=$(printf '%s\n' "$list" | fzf --layout=reverse --tiebreak=index \
            --delimiter=$'\t' --with-nth=1,2,3 \
            --prompt='ssh> ' \
            --header='enter: connect   ctrl-a: add host   ctrl-e: edit list   ctrl-y: copy' \
            --expect=ctrl-a,ctrl-e,ctrl-y \
            --preview-window=right:55%:wrap \
            --preview "bash $(printf '%q' "$self_path") __ssh_preview {1} {2} {3}") || return 0

        key=$(sed -n '1p' <<<"$out")
        row=$(sed -n '2p' <<<"$out")

        case "$key" in
            ctrl-a)
                local f new_host new_note
                f=$(_lx_ssh_ensure_custom_file)
                read -rp "Add SSH host (e.g. root@10.0.0.100 or -p 2222 user@host): " new_host
                if [[ -n "$new_host" ]]; then
                    read -rp "Note (optional): " new_note
                    if [[ -n "$new_note" ]]; then
                        printf '%s  # %s\n' "$new_host" "$new_note" >>"$f"
                    else
                        printf '%s\n' "$new_host" >>"$f"
                    fi
                fi
                continue
                ;;
            ctrl-e)
                local f
                f=$(_lx_ssh_ensure_custom_file)
                "${EDITOR:-nvim}" "$f"
                continue
                ;;
            ctrl-y)
                [[ -n "$row" ]] || return 0
                IFS=$'\t' read -r target src note <<<"$row"
                _lx_copy "ssh" "$target"
                echo "Copied: $target"
                LX_POPUP_HOLD=1
                return 0
                ;;
            *)
                [[ -n "$row" ]] || return 0
                IFS=$'\t' read -r target src note <<<"$row"
                _lx_ssh_connect "$target"
                return $?
                ;;
        esac
    done
}

# ---- Clipboard log picker (terminal copies: prefix+f, f ctrl-y, pbcopy) ----

_lx_clip_preview() {
    local ts="$1" src="$2" enc="$3"
    local text
    text=$(printf '%s' "$enc" | _lx_decode)
    printf 'Copied: %s  [%s]\n' "$ts" "$src"
    if [[ -f "$text" ]]; then
        printf 'File:   %s\n\n' "$text"
        if command -v bat >/dev/null 2>&1; then
            bat --color=always --style=plain --line-range=:80 --paging=never "$text" 2>/dev/null || head -n 80 "$text"
        else
            head -n 80 "$text"
        fi
    elif [[ -d "$text" ]]; then
        printf 'Dir:    %s\n\n' "$text"
        # shellcheck disable=SC2012  # human-readable directory preview
        ls -la "$text" | head -n 40
    else
        printf '\n%s\n' "$text"
    fi
}

_lx_clip_list() {
    local file
    file=$(_lx_clip_file)
    [[ -s "$file" ]] || return 0
    # Newest first, deduplicated by encoded payload
    perl -ne '
        chomp;
        push @lines, $_;
        END {
            my %seen;
            for (my $i = $#lines; $i >= 0; $i--) {
                my ($ts, $src, $enc) = split /\t/, $lines[$i], 3;
                next if !defined($enc) || $enc eq "" || $seen{$enc}++;
                (my $disp = $enc) =~ s/\\([\\tnr])/$1 eq "n" ? " ↵ " : $1 eq "t" ? " " : $1 eq "r" ? "" : "\\"/ge;
                $disp = substr($disp, 0, 117) . "..." if length($disp) > 120;
                print "$ts\t$src\t$disp\t$enc\n";
            }
        }
    ' "$file"
}

_lx_clip_remove() {
    local target_enc="$1" file tmp
    file=$(_lx_clip_file)
    [[ -f "$file" ]] || return 0
    tmp=$(mktemp "$(dirname "$file")/clip.XXXXXX") || return 1
    if awk -F'\t' -v t="$target_enc" '$3 != t { print }' "$file" >"$tmp"; then
        mv -f "$tmp" "$file" || rm -f "$tmp"
    else
        rm -f "$tmp"
    fi
}

_lx_clip() {
    if [[ "${1-}" == "--clear" ]]; then
        rm -f "$(_lx_clip_file)"
        echo "Cleared terminal clipboard log."
        return 0
    fi

    local self_path="${BASH_SOURCE[0]}"
    local list out key row ts src _disp enc text
    while true; do
        list=$(_lx_clip_list)
        if [[ -z "$list" ]]; then
            echo "lx clip: no terminal copies logged yet (copies from prefix+f, f ctrl-y, and pbcopy appear here)."
            return 0
        fi

        out=$(printf '%s\n' "$list" | fzf --layout=reverse --tiebreak=index \
            --delimiter=$'\t' --with-nth=1,2,3 --nth=1,2,3 \
            --prompt='clip> ' \
            --header='enter: copy back   ctrl-o: open path in nvim   ctrl-e: run/edit   ctrl-x: delete' \
            --expect=ctrl-o,ctrl-e,ctrl-x \
            --preview-window=right:55%:wrap \
            --preview "bash $(printf '%q' "$self_path") __clip_preview {1} {2} {4}") || return 0

        key=$(sed -n '1p' <<<"$out")
        row=$(sed -n '2p' <<<"$out")
        [[ -n "$row" ]] || return 0
        IFS=$'\t' read -r ts src _disp enc <<<"$row"
        text=$(printf '%s' "$enc" | _lx_decode)

        case "$key" in
            ctrl-x)
                _lx_clip_remove "$enc"
                continue
                ;;
            ctrl-o)
                if [[ -e "$text" ]]; then
                    "${EDITOR:-nvim}" "$text"
                else
                    echo "lx clip: not an existing local path: $text" >&2
                fi
                return 0
                ;;
            ctrl-e)
                local cmdline
                read -r -e -i "$text" -p "$ " cmdline || return 0
                [[ -n "$cmdline" ]] && eval "$cmdline"
                return $?
                ;;
            *)
                printf '%s' "$text" | command pbcopy
                echo "Copied back to clipboard."
                LX_POPUP_HOLD=1
                return 0
                ;;
        esac
    done
}

# ---- Quick timer ----

_lx_parse_duration() {
    local raw="$1" total=0 rest num unit
    raw="${raw// /}"
    if [[ "$raw" =~ ^[0-9]+$ ]]; then
        # Bare number = minutes
        printf '%d' "$((10#$raw * 60))"
        return 0
    fi
    rest="$raw"
    while [[ -n "$rest" ]]; do
        if [[ "$rest" =~ ^([0-9]+)([hmsHMS])(.*)$ ]]; then
            num=$((10#${BASH_REMATCH[1]}))
            unit="${BASH_REMATCH[2]}"
            rest="${BASH_REMATCH[3]}"
            case "$unit" in
                h|H) total=$((total + num * 3600)) ;;
                m|M) total=$((total + num * 60)) ;;
                s|S) total=$((total + num)) ;;
            esac
        else
            return 1
        fi
    done
    ((total > 0)) || return 1
    printf '%d' "$total"
}

_lx_fmt_remaining() {
    local secs="$1"
    ((secs < 0)) && secs=0
    local h=$((secs / 3600)) m=$(((secs % 3600) / 60)) s=$((secs % 60))
    if ((h > 0)); then
        printf '%dh %02dm %02ds' "$h" "$m" "$s"
    elif ((m > 0)); then
        printf '%dm %02ds' "$m" "$s"
    else
        printf '%ds' "$s"
    fi
}

_lx_timer_start() {
    local dur="$1"
    shift
    local label="${*:-Timer ($dur)}"
    local secs
    if ! secs=$(_lx_parse_duration "$dur"); then
        echo "lx timer: invalid duration '$dur' (examples: 10, 25m, 90s, 1h30m)" >&2
        return 1
    fi

    local dir now end_epoch end_hm id state_file pid
    dir="$(_lx_state_dir)/timers"
    mkdir -p "$dir"
    now=$(date +%s)
    end_epoch=$((now + secs))
    end_hm=$(date -r "$end_epoch" '+%H:%M')
    id="${end_epoch}_$$_${RANDOM}"
    state_file="$dir/${id}.tsv"

    (
        trap 'rm -f "$state_file"' EXIT
        sleep "$secs"
        osascript - "$label" "$dur" <<'APPLESCRIPT' >/dev/null 2>&1 || true
on run argv
    set lbl to item 1 of argv
    set durStr to item 2 of argv
    display notification lbl & " (" & durStr & ")" with title "Timer done" sound name "Glass"
end run
APPLESCRIPT
    ) </dev/null >/dev/null 2>&1 &
    pid=$!
    disown "$pid" 2>/dev/null || true

    printf '%s\t%s\t%s\t%s\n' "$pid" "$end_epoch" "$dur" "${label//$'\t'/ }" >"$state_file"
    printf 'Timer set: %s (ends %s) — %s [pid %s]\n' "$dur" "$end_hm" "$label" "$pid"
    LX_POPUP_HOLD=1
}

_lx_timer_list() {
    local dir now f pid end_epoch dur label rem end_hm
    dir="$(_lx_state_dir)/timers"
    [[ -d "$dir" ]] || return 0
    now=$(date +%s)
    for f in "$dir"/*.tsv; do
        [[ -f "$f" ]] || continue
        IFS=$'\t' read -r pid end_epoch dur label <"$f"
        if [[ -z "$pid" ]] || ! kill -0 "$pid" 2>/dev/null; then
            rm -f "$f"
            continue
        fi
        rem=$((end_epoch - now))
        end_hm=$(date -r "$end_epoch" '+%H:%M')
        printf '%s\t%s\t%s left\tends %s\t%s\t%s\n' "$f" "$pid" "$(_lx_fmt_remaining "$rem")" "$end_hm" "$dur" "$label"
    done
}

_lx_timer() {
    if (($# > 0)); then
        _lx_timer_start "$@"
        return $?
    fi

    local list out key row f pid rem end_hm dur label
    while true; do
        list=$(_lx_timer_list)
        if [[ -z "$list" ]]; then
            echo "No active timers."
            read -rp "Start timer — duration (e.g. 15m, 90s; empty to cancel): " dur
            [[ -n "$dur" ]] || return 0
            read -rp "Label (optional): " label
            _lx_timer_start "$dur" ${label:+"$label"}
            return $?
        fi

        out=$(printf '%s\n' "$list" | fzf --layout=reverse --tiebreak=index \
            --delimiter=$'\t' --with-nth=3,4,6 \
            --prompt='timers> ' \
            --header='ctrl-x: cancel timer   ctrl-n: new timer   enter: details' \
            --expect=ctrl-x,ctrl-n \
            --preview-window=down:3:wrap \
            --preview 'printf "Label: %s\nRemaining: %s (%s, duration %s)\nPID: %s\n" {6} {3} {4} {5} {2}') || return 0

        key=$(sed -n '1p' <<<"$out")
        row=$(sed -n '2p' <<<"$out")

        case "$key" in
            ctrl-n)
                read -rp "Duration (e.g. 15m, 90s): " dur
                [[ -n "$dur" ]] || continue
                read -rp "Label (optional): " label
                _lx_timer_start "$dur" ${label:+"$label"}
                continue
                ;;
            ctrl-x)
                [[ -n "$row" ]] || continue
                IFS=$'\t' read -r f pid rem end_hm dur label <<<"$row"
                kill "$pid" 2>/dev/null || true
                rm -f "$f"
                echo "Cancelled timer: $label"
                continue
                ;;
            *)
                [[ -n "$row" ]] || return 0
                IFS=$'\t' read -r f pid rem end_hm dur label <<<"$row"
                printf '%s — %s (%s)\n' "$label" "$rem" "$end_hm"
                return 0
                ;;
        esac
    done
}

# ---- Launcher menu (pinned utilities first, then shell functions) ----

_lx_pinned_entries() {
    # Format: title<TAB>description<TAB>cmd<TAB>mode (run|edit)
    cat <<'EOF'
Chrome: Tabs	Search open Chrome tabs — enter: focus, ctrl-x: close, ctrl-y: copy URL	lx tabs	run
Chrome: Bookmarks	Search Chrome bookmarks — enter: open, ctrl-y: copy URL	lx marks	run
Chrome: History	Search Chrome history — enter: open, ctrl-y: copy URL	lx hist	run
SSH: Connect	Pick an SSH host (~/external/ssh-hosts.txt + ~/.ssh/config + known_hosts)	lx ssh	run
Clip: Terminal Copies	Browse recent terminal copies (prefix+f, f ctrl-y, pbcopy)	lx clip	run
Timer: Start…	Type duration and optional label, e.g. 25m tea (macOS notification)	lx timer 	edit
Timer: Active	List or cancel running timers (or start a new one)	lx timer	run
Shell: Windows (AeroSpace)	Fuzzy-switch to any AeroSpace window (win)	win	run
Shell: Search Functions	Fuzzy-search your shell functions with bat preview (funcsearch)	funcsearch	run
Shell: New Worktree	Create a Twigly ticket worktree and cd into it (worktree)	worktree	run
Shell: Close Spaces	Close the herdr workspaces listed in CLOSE_SPACES	close_spaces	run
Shell: Refresh AeroSpace	Kill and reopen AeroSpace so all windows fall back into place	refresh_aerospace	run
Edit: .bashrc	Open ~/.bashrc in Neovim (bopen)	bopen	run
Edit: external .bashrc	Open ~/external/.bashrc in Neovim (ebopen)	ebopen	run
Edit: Neovim init	Open ~/.config/nvim/init.lua in Neovim (vopen)	vopen	run
EOF
}

_lx_menu() {
    local dir self had=0
    dir=$(mktemp -d) || return 1
    self="${BASH_SOURCE[0]}"

    local -a items=()
    local -A pinned_cmds=()
    local idx=0

    # 1. Pinned reach-for utilities first
    local title desc cmd mode base_cmd
    while IFS=$'\t' read -r title desc cmd mode; do
        [[ -n "$cmd" ]] || continue
        idx=$((idx + 1))
        base_cmd="${cmd%% *}"
        pinned_cmds["$base_cmd"]=1
        {
            printf '# %s\n' "$title"
            [[ -n "$desc" ]] && printf '# %s\n' "$desc"
            printf '# command: %s\n' "$cmd"
            if declare -f "$base_cmd" >/dev/null 2>&1; then
                printf '\n'
                declare -f "$base_cmd"
            fi
        } >"$dir/$idx"
        items+=("$(printf '%d\t★ %s\t%s\t%s\t%s\t%s\t%s' "$idx" "$title" "$desc" "$cmd" "$mode" "$self" "1")")
    done < <(_lx_pinned_entries)

    # 2. All user shell functions (same scope as funcsearch)
    shopt -q extdebug && had=1
    shopt -s extdebug
    local _ fn fline ffile fcomment
    while read -r _ _ fn; do
        [[ "$fn" == _* || "$fn" == "lx" || "$fn" == "lx_clip_log" || "$fn" == "pbcopy" ]] && continue
        [[ -n "${pinned_cmds[$fn]+x}" ]] && continue
        read -r _ fline ffile < <(declare -F "$fn")
        case "$ffile" in
            "$HOME"/.bashrc | "$HOME"/.bash_profile | "$HOME"/.dotfiles/* | "$HOME"/external/* | "$HOME"/home_server/* | "$HOME"/.config/bansho/*) ;;
            *) continue ;;
        esac
        # Grab comment line directly above the function definition if present
        fcomment=""
        if ((fline > 1)) && [[ -r "$ffile" ]]; then
            fcomment=$(sed -n "$((fline - 1))p" "$ffile" 2>/dev/null)
            if [[ "$fcomment" =~ ^[[:space:]]*#[[:space:]]*(.*)$ ]]; then
                fcomment="${BASH_REMATCH[1]}"
            else
                fcomment=""
            fi
        fi
        idx=$((idx + 1))
        {
            declare -f "$fn"
            printf '\nvim +%s %s\n' "$fline" "$ffile"
        } >"$dir/$idx"
        items+=("$(printf '%d\tfn: %s\t%s\t%s\trun\t%s\t%s' "$idx" "$fn" "$fcomment" "$fn" "$ffile" "$fline")")
    done < <(declare -F)
    ((had)) || shopt -u extdebug

    local out key row sel_cmd sel_mode sel_file sel_line
    out=$(printf '%s\n' "${items[@]}" | fzf --layout=reverse --tiebreak=index \
        --delimiter=$'\t' --with-nth=2,3 --nth=2,3,4 \
        --prompt='lx> ' \
        --header='enter: run   ctrl-e: edit & run   ctrl-o: open in nvim   ctrl-y: copy' \
        --expect=ctrl-e,ctrl-o,ctrl-y \
        --preview-window=right:55% \
        --preview "bat --color=always --language bash --style=plain --paging=never $(printf '%q' "$dir")/{1} 2>/dev/null || cat $(printf '%q' "$dir")/{1}")
    local rc=$?
    rm -rf "$dir"
    ((rc == 0)) || return 0

    key=$(sed -n '1p' <<<"$out")
    row=$(sed -n '2p' <<<"$out")
    [[ -n "$row" ]] || return 0
    IFS=$'\t' read -r _ _ _ sel_cmd sel_mode sel_file sel_line <<<"$row"

    case "$key" in
        ctrl-o)
            if [[ -n "$sel_file" && -n "$sel_line" ]]; then
                "${EDITOR:-nvim}" "+$sel_line" "$sel_file"
            fi
            ;;
        ctrl-y)
            _lx_copy "lx" "$sel_cmd"
            echo "Copied: $sel_cmd"
            LX_POPUP_HOLD=1
            ;;
        ctrl-e)
            local full
            read -r -e -i "${sel_cmd} " -p "$ " full || return 0
            [[ -n "$full" ]] && eval "$full"
            ;;
        *)
            if [[ "$sel_mode" == "edit" ]]; then
                local full
                read -r -e -i "$sel_cmd" -p "$ " full || return 0
                [[ -n "$full" ]] && eval "$full"
            else
                eval "$sel_cmd"
            fi
            ;;
    esac
}

# ---- Floating Ghostty popup launcher (triggered globally via ctrl+shift+p) ----

_lx_ghostty_popup() {
    local sub="${1:-menu}"
    export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:${PATH:-}"

    # Check whether lx-popup is already focused (toggle closed) or stale on another workspace (close & reopen here)
    local was_focused=0
    if command -v aerospace >/dev/null 2>&1; then
        local focused_title
        focused_title=$(aerospace list-windows --focused --format '%{window-title}' 2>/dev/null || true)
        [[ "$focused_title" == "lx-popup" ]] && was_focused=1
    fi

    # Kill any existing lx-popup Ghostty instance so we never leave stuck windows or jump workspaces
    local pids
    pids=$(pgrep -f -- '--title=lx-popup' 2>/dev/null || true)
    if [[ -n "$pids" ]]; then
        # shellcheck disable=SC2086  # intentional word splitting of PIDs
        kill $pids 2>/dev/null || true
        ((was_focused)) && return 0
        sleep 0.1
    fi

    local bash_bin="/opt/homebrew/bin/bash"
    [[ -x "$bash_bin" ]] || bash_bin="$(command -v bash)"
    local self="${BASH_SOURCE[0]}"

    /usr/bin/open -na Ghostty.app --args \
        --title=lx-popup \
        --window-width=110 \
        --window-height=30 \
        --window-save-state=never \
        --confirm-close-surface=false \
        --quit-after-last-window-closed=true \
        --shell-integration=none \
        -e "$bash_bin" "$self" __popup_run "$sub"
}

_lx_popup_run() {
    local sub="${1:-menu}"
    export PATH="/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:$HOME/.local/bin:${PATH:-}"
    shopt -s expand_aliases
    # Load user's functions, aliases, and exports (non-interactive skips slow prompt/init hooks)
    if [[ -f "$HOME/.bash_profile" ]]; then
        source "$HOME/.bash_profile"
    elif [[ -f "$HOME/.bashrc" ]]; then
        source "$HOME/.bashrc"
    fi
    # Fill the floating popup window instead of .bash_profile's 40% inline height
    export FZF_DEFAULT_OPTS="--height=100% --layout=reverse --info=inline --border --margin=0 --padding=0 --bind 'ctrl-n:down,ctrl-p:up'"

    local orig_pwd="$PWD" rc=0
    LX_POPUP_HOLD=0
    lx "$sub" || rc=$?

    if ((rc != 0)); then
        printf '\n\033[2mPress any key to close…\033[0m'
        read -rsn1 || true
    elif [[ "$PWD" != "$orig_pwd" ]]; then
        # Command cd'd (e.g. worktree, cddot): drop into an interactive shell there
        local bash_bin="/opt/homebrew/bin/bash"
        [[ -x "$bash_bin" ]] || bash_bin="$(command -v bash)"
        exec "$bash_bin" -il
    elif ((LX_POPUP_HOLD)); then
        sleep 0.9
    fi
}

_lx_help() {
    cat <<'EOF'
lx — terminal launcher (Ghostty floating popup + fzf pickers)

Usage:
  lx                 Menu: Ghostty palette entries first, then your shell functions
  lx popup [SUB]     Open lx in a floating Ghostty popup window (bound to ctrl+shift+p)
  lx tabs            Chrome open tabs (enter: focus, ctrl-x: close, ctrl-y: copy URL)
  lx marks           Chrome bookmarks search (enter: open, ctrl-y: copy URL)
  lx hist            Chrome history search (enter: open, ctrl-y: copy URL)
  lx ssh             SSH host picker (~/external/ssh-hosts.txt + ~/.ssh/config + known_hosts)
  lx clip [--clear]  Terminal copy log (prefix+f, f ctrl-y, pbcopy)
  lx timer [DUR MSG] Start a timer (e.g. `lx timer 25m tea`) or list/cancel active timers
  lx help            Show this help
EOF
}

lx() {
    local sub="${1:-menu}"
    (($# > 0)) && shift
    case "$sub" in
        menu) _lx_menu "$@" ;;
        popup) _lx_ghostty_popup "$@" ;;
        __popup_run) _lx_popup_run "$@" ;;
        tabs) _lx_tabs "$@" ;;
        marks|bookmarks) _lx_marks "$@" ;;
        hist|history) _lx_hist "$@" ;;
        ssh) _lx_ssh "$@" ;;
        clip) _lx_clip "$@" ;;
        timer|timers) _lx_timer "$@" ;;
        clip-log) lx_clip_log "$@" ;;
        __ssh_preview) _lx_ssh_preview "$@" ;;
        __clip_preview) _lx_clip_preview "$@" ;;
        -h|--help|help) _lx_help ;;
        *)
            echo "lx: unknown command '$sub' (try: lx help)" >&2
            return 1
            ;;
    esac
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    lx "$@"
fi
