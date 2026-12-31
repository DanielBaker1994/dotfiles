#!/usr/bin/env python3
"""copy-path — Rex prefix+f / prefix+y / prefix+F: copy paths, tokens, lines, and command output.

  copy-path.py overlay                    prefix+f: hint overlay; rex/init.lua gathers the pane's screen/cwd/title/rect into
                                          the file $COPY_PATH_CTX and opens this as a float, so no rex call is made here
                                          unless the scrollback can change the answer (command scrolled off, or a remote
                                          pane whose dir the prompt doesn't show). Letters copy; Shift+letter pastes;
                                          Space toggles multi-select: a label then marks/unmarks
                                          (overlay stays open); Enter/Space copies the marks newline-joined, Shift+label
                                          marks it and pastes all marks shell-quoted on one line; Esc cancels)
  copy-path.py copy-output SESSION BLOCK  prefix+y: copy the last command's full unwrapped output
  copy-path.py grab SESSION BLOCK         prefix+F: fzf scrollback grabber (paths, tokens, lines)
  copy-path.py toast TEXT                 only the "Copied: TEXT" toast (bash/copy.sh: ctrl-y in fzf)

Everything is decided locally from the pane's text and metadata (prompt shape,
PS1 dir, terminal title, recent scrollback pwd/cd), so it works identically
inside locked-down ssh sessions where remote clipboard / vim / OSC 52 are blocked.
Settings: rex/copy-path.toml, overridden per machine by ~/external/rex/copy-path.toml. Log: ~/Library/Logs/dotfiles/copy-path.log
"""

import json
import os
import posixpath
import re
import select
import shlex
import signal
import subprocess
import sys
import termios
import time
import tty
import unicodedata

HERE = os.path.dirname(os.path.realpath(__file__))
CTX_ENV = "COPY_PATH_CTX"   # path of the context file rex/init.lua wrote
STAMP = "~/Library/Caches/dotfiles/copy-path.stamp"   # mtime = the key press

# Leading prompt prefixes: vi-mode "(INS) ", "(venv) ", "[prod] ", "[12:34:56] ",
# "[2026-12-05 12:34:56] ", "[0] ", or bare timestamps "12:34:56 ".
# Bracketed prefixes exclude '@' and '/' so "[user@host /dir]" isn't eaten as a tag.
PREFIX = r"(?:(?:\(\S+\)\s*)|(?:\[[^\]@/\n]+\]\s+)|(?:\d{4}-\d{2}-\d{2}\s+)|(?:\d{1,2}:\d{2}(?::\d{2})?\s+))*"
END = r"(?: |$)"  # pane.read drops the trailing space after an empty prompt
# A right prompt (zsh RPROMPT / starship right_format) on the input row: 2+ spaces, then
# single-space-separated segments ("took 3s", "✘ 1", "k8s:ctx") ending in a clock "10:58".
RPROMPT_TAIL = re.compile(r"\s{2,}(?:\S+ )*\d{1,2}:\d{2}(?::\d{2})?(?: ?[AaPp][Mm])?\s*$")


def command_after(line, m):
    """The command typed after prompt match `m`, minus any right prompt."""
    return RPROMPT_TAIL.sub("", line[m.end():]).strip()

# Prompt input-row shapes:
#   - starship/pure/p10k: "❯ ", "(INS) ❌ 130 ❯ "
#   - user@host (bash/zsh/fedora/fish/prod): "u@h:/x$", "[u@h:/x]$", "[u@h x]$",
#     "u@h:/x $", "u@h:/x (main)$", "u@h [/x]$", "u@h ~/x>", "u@h x %"
#   - host:/dir without user@ (alpine/containers/csh): "prod:/var/log# ", "[prod:/var/log]$ "
#   - dir-first: "~/x $", "/var/log #", "[/var/log]$", "~/x (main) $"
#   - Kali/Parrot/box-drawing: "└─$", "└──╼ $", "╰─$", "└─[$]"
#   - macOS bash: "host:dir user$"
#   - oh-my-zsh robbyrussell: "➜  dir git:(main) ✗"
#   - dir-less shell: "bash-5.2$", "-bash-4.2$", "sh-5.1#"
PROMPT_REGEX = (
    r"❯ ?"
    rf"|^{PREFIX}\[?[\w.-]+@[\w.-]+(?:[: ]\s*[^\s\]$#%>]*(?:\s+(?:\([^)\n]+\)|\[[^\]\n]+\]|git:\(\S+\)))*)?\]?\s?[$#%>] ?"
    rf"|^{PREFIX}\[?[\w.-]+:(?:~|/)[^\s\]$#%>]*(?:\s+(?:\([^)\n]+\)|\[[^\]\n]+\]))?\]?\s?[$#%>]{END}"
    rf"|^{PREFIX}\[?[~/][^\s\]$#%>]*(?:\s+(?:\([^)\n]+\)|\[[^\]\n]+\]))?\]?\s?[$#%>]{END}"
    rf"|^{PREFIX}[└╰]─+(?:╼ )?\[?[$#%❯]\]? ?"
    rf"|^{PREFIX}[\w.-]+:\S+ [\w.-]+[$#]{END}"
    rf"|^{PREFIX}➜\s+\S+(?:\s+git:\(\S+\))?(?:\s+[✗✘])?{END}"
    rf"|^{PREFIX}-?(?:ba|z|k|da|c|tc)?sh-[\d.]+[$#%>]{END}"
)
# Bare "$ ", "# ", "% ", "> " on line 2 of a multi-line prompt (only when a header sits above).
BARE_PROMPT_REGEX = rf"^{PREFIX}[$#%>]{END}"

# Dir inside an input row's prompt text (after stripping the command); first (?P<dir>…) wins.
DIR_REGEX = [
    rf"^{PREFIX}[\w.-]+:(?P<dir>[^\s\]$#%>]+) [\w.-]+[$#]",            # macOS bash: host:dir user$
    r":(?P<dir>(?:~(?:/[^\s\])$#%>❯]*)?|/[^\s\])$#%>❯]*))",            # user@host:/dir$, [u@h:/dir]$, host:/dir#
    r"\[(?P<dir>(?:~(?:/[^\s\]]*)?|/[^\s\]]*))\]",                     # user@host [/dir]$, [/dir]$
    r"(?:^|[\s(])(?P<dir>(?:~(?:/[^\s\])$#%>❯]*)?|/[^\s\])$#%>❯]*))",  # "~/x ❯", "u@h /dir %", "u@h ~/c/x>"
    rf"^{PREFIX}➜\s+(?P<dir>\S+)",                                     # oh-my-zsh robbyrussell
    r"[\w.-]+@[\w.-]+\s+(?P<dir>[^\s\[\]()$#%>]+)",                    # [u@h proj]$, u@h proj %
    r"[\w.-]+@[\w.-]+:(?P<dir>[^\s\[\]()$#%>]+)",                      # u@h:proj$
]

# Dir in the header row(s) above a symbol-only input row (multi-line prompts).
HEADER_REGEX = [
    r"[-─]\s*\[(?P<dir>(?:~(?:/[^\s\]]*)?|/[^\s\]]*))\]",              # Kali/Parrot: ┌──(u㉿h)-[~/x]
    r":(?P<dir>(?:~(?:/[^\s\])$#%>❯]*)?|/[^\s\])$#%>❯]*))",            # u@h:/dir, [u@h:/dir], [12:34] u@h:~/x
    r"^\S+@\S+\s+(?:MINGW|MSYS|UCRT|CLANG)\S*\s+(?P<dir>\S+)",         # Git Bash
    r"[\w.-]+@[\w.-]+\s+\[?(?P<dir>(?:~(?:/[^\s\])$#%>❯]*)?|/[^\s\])$#%>❯]*))",  # u@h /dir, [u@h /dir]
    r"^(?:.*\sin\s)?(?P<dir>(?:~(?:/[^\s\])$#%>❯]*)?|/[^\s\])$#%>❯]*))",         # starship/pure: "~/x via …", "root in h in ~"
    r"^(?P<dir>[^\s/~:@\[]\S*)(?:\s+(?:on|via|is|took||git:|\()|$)",            # starship truncated: "a/proj  main"
]

# A pane running one of these is on another machine: its prompt's ~ isn't ours.
REMOTE_COMMANDS = ["ssh", "mosh", "mosh-client", "autossh", "et", "telnet", "docker",
                   "podman", "kubectl", "lxc", "multipass", "vagrant", "tsh", "gcloud", "aws"]

DEFAULTS = {
    "scope": "output",
    "timeout_ms": 8000,
    "prompt_regex": PROMPT_REGEX,
    "bare_prompt_regex": BARE_PROMPT_REGEX,
    "prompt_height": 3,
    "use_ps1": False,
    "ps1_dir_regex": DIR_REGEX,
    "ps1_header_regex": HEADER_REGEX,
    "remote_commands": REMOTE_COMMANDS,
    "remote_home_template": "",
    "scrollback_lines": 400,
    "toast_copied": True,
    "list_commands": ["ls", "ll", "la", "l", "lsize", "eza", "exa", "lsd", "fd", "find", "tree"],
    "ignore_regex": r"^(\w+://|-|[\d.,:_/-]+$|[0-9a-f]{7,40}$)",
    "check_exists": False,
    "alphabet": "asdfghjklwertyuiopzxcvbnm",
    "style": {"hint_fg": "#1e1e2e", "hint_bg": "#f9e2af", "match_fg": "#f9e2af",
              "dim_fg": "#6c7086", "status_fg": "#cdd6f4", "status_bg": "#313244",
              "mark_fg": "#1e1e2e", "mark_bg": "#a6e3a1"},
}


def load_config(paths=(os.path.join(HERE, "copy-path.toml"), os.path.expanduser("~/external/rex/copy-path.toml"))):
    """DEFAULTS, then rex/copy-path.toml (tuned prompt regexes), then this machine's ~/external/rex/copy-path.toml."""
    import tomllib
    cfg = json.loads(json.dumps(DEFAULTS))
    for path in ([paths] if isinstance(paths, str) else paths):
        try:
            with open(path, "rb") as f:
                user = tomllib.load(f)
        except FileNotFoundError:
            continue
        for key, value in user.items():
            if key == "style":
                cfg["style"].update(value)
            else:
                cfg[key] = value
    for key in ("ps1_dir_regex", "ps1_header_regex"):
        if isinstance(cfg[key], str):
            cfg[key] = [cfg[key]]
    return cfg


# ---------------------------------------------------------------------------
# Rex: the target pane is (session, block); every rex call passes -s (rex finds blocks only in the caller's session)

REX_APP_CLI = os.path.expanduser("~/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex")
TARGET = (os.environ.get("COPY_PATH_SESSION", ""), os.environ.get("COPY_PATH_BLOCK", ""))
LOG = os.path.expanduser("~/Library/Logs/dotfiles/copy-path.log")


def rex(*args, data=None):
    exe = next((p for p in [*(os.path.join(d, "rex") for d in os.environ.get("PATH", "").split(os.pathsep) if d), REX_APP_CLI]
                if os.access(p, os.X_OK)), "rex")
    r = subprocess.run([exe, *args], input=data, capture_output=True, text=True)
    if r.returncode:
        raise RuntimeError(f"rex {' '.join(args[:3])}: {(r.stderr or r.stdout).strip()}")
    return r.stdout


def rexj(*args):
    return json.loads(rex(*args) or "null")


def block_call(method, args="{}"):
    return rexj("block", "call", "-s", TARGET[0], "-b", TARGET[1], method, args)


def log(message):
    try:
        os.makedirs(os.path.dirname(LOG), exist_ok=True)
        with open(LOG, "a") as f:
            f.write(f"{time.strftime('%FT%T')} {message}\n")
    except OSError:
        pass


def focused_pane_id():
    return TARGET[1]


def refocus():
    """Give focus back to the pane the overlay covers (else Rex picks another pane when the float closes)."""
    try:
        rex("api", "call", "session.focus_block", json.dumps({"session_id": TARGET[0], "block_id": TARGET[1]}))
    except Exception as e:
        log(f"refocus: {e}")


def is_remote(pane_id, cfg):
    """True when the pane's foreground is ssh/mosh/docker exec… (then its prompt's ~ and cwd aren't ours)."""
    try:
        fg = block_call("process").get("foreground") or {}
    except Exception as e:
        log(f"process: {e}")
        return True   # unknown: don't trust the local cwd / $HOME
    return os.path.basename(fg.get("argv0") or fg.get("name") or "") in cfg["remote_commands"]


def pane_info():
    """(cwd of the foreground program, terminal title)."""
    try:
        cwd = (block_call("process").get("foreground") or {}).get("cwd")
    except Exception:
        cwd = None
    try:
        title = block_call("title").get("title")
    except Exception:
        title = None
    return cwd, title


def read_rows(unwrap, lines=None):
    """The pane's screen + scrollback as rows (unwrapped: one row per logical line), last `lines` of them."""
    text = rex("capture", "-s", TARGET[0], "-b", TARGET[1], *(["--unwrap", "--trim"] if unwrap else []))
    rows = text.split("\n")
    if rows and rows[-1] == "":
        rows.pop()
    return rows[-lines:] if lines else rows


def send_text(text):
    rex("send", "-s", TARGET[0], "-b", TARGET[1], text)


# ---------------------------------------------------------------------------
# finding prompts, PWD and paths (pure: rows of text in, hits out)


# plain classes, not dataclasses: importing dataclasses costs ~10ms per prefix+f
class Region:
    def __init__(self, start, end, command="", dir=None, user=None, host=None):
        self.start = start      # first row of the output
        self.end = end          # one past the last row
        self.command = command  # command that produced it ("" = unknown)
        self.dir = dir          # dir shown in the prompt it ran under
        self.user = user        # user shown in that prompt (remote ~ of root is /root)
        self.host = host        # host shown in that prompt (detects ssh hops)


class Hit:
    def __init__(self, text, copy, spans=None, label="", raw=None):
        self.text = text            # as seen on screen
        self.copy = copy            # what gets copied
        self.raw = text if raw is None else raw
        self.spans = spans or []    # [(row, start, end)] char indices
        self.label = label


def display_width(text):
    return sum(2 if unicodedata.east_asian_width(c) in "WF" else 1 for c in text)


def _match_prompt(row_text, prompt_re):
    return prompt_re.search(row_text)


def prompt_text(rows, row, cfg, joined=None):
    """The input row minus the command typed after the prompt (a path in the
    command is not the prompt's dir)."""
    line = joined if joined is not None else rows[row]
    m = re.search(cfg["prompt_regex"], line) or re.match(cfg["bare_prompt_regex"], line)
    return line[:m.end()] if m else line


def second_line(text):
    """A prompt's input row that is only a symbol ("❯", "(INS) ❌ 130 ❯", "└─$",
    "$"): the rest of the prompt (its dir) is on the rows above."""
    return not re.search(r"\w", re.sub(r"\(\S*\)|\d+", "", text))


def first_dir(patterns, text):
    for pattern in patterns:
        m = re.search(pattern, text)
        if m and m.group("dir"):
            return m.group("dir")
    return None


PROMPT_HEADER_HINT = re.compile(
    r"@|㉿|┌|╭|\sin\s|MINGW|MSYS|UCRT|CLANG||\svia\s|\son\s|[\w.-]+:[~/]|^\[?~(?:/\S*)?\]?(?:\s|$)"
)


def _is_bare_header(line):
    """True when `line` plausibly serves as line 1 above a bare `$`/`#`/`%`/`>` prompt."""
    if PROMPT_HEADER_HINT.search(line):
        return True
    # Bare directory line like "/var/log" or "/opt/app (main)", but not "/var/log/foo.log"
    m = re.match(r"^\s*\[?(?P<p>/[^\s\]]*)\]?(?:\s+(?:\([^)]+\)|\[[^\]]+\]))?\s*$", line)
    if m:
        base = posixpath.basename(m.group("p").rstrip("/"))
        return not (base and "." in base and not base.startswith("."))
    return False


def header_dir(rows, row, cfg, prompt_re=None):
    """(row, dir) of the nearest prompt header above input row `row`, or None."""
    if prompt_re is None:
        prompt_re = re.compile(cfg["prompt_regex"])
    limit = max(-1, row - int(cfg["prompt_height"]))
    for r in range(row - 1, limit, -1):
        line = rows[r]
        if not line.strip():
            break
        if prompt_re.search(line):
            break
        d = first_dir(cfg["ps1_header_regex"], line)
        if d:
            return r, d
    return None


def prompt_dir(rows, row, cfg, joined=None):
    """Dir printed by the prompt whose input row is `row`: the input row
    itself, else a header row above it (a multi-line prompt). It can be a
    full path (/x, ~/x) or only what the prompt shows ("proj", "~/.d/h")."""
    text = prompt_text(rows, row, cfg, joined=joined)
    d = first_dir(cfg["ps1_dir_regex"], text)
    if d or not second_line(text):
        return d
    header = header_dir(rows, row, cfg)
    return header[1] if header else None


USER_HOST_REGEX = re.compile(
    r"(?:^|[\s(\[])(?P<u1>[\w.-]+)(?:@|㉿)(?P<h1>[\w.-]+)"
    r"|^(?P<u2>\w[\w.-]*)\s+in\s+(?:[^\w\s]+\s+)?(?P<h2>[\w.-]+)\s+in\s+"
    r"|^(?P<u3>\w[\w.-]*)\s+in\s+"
)


def prompt_user_host(rows, row, cfg, joined=None):
    limit = max(-1, row - int(cfg["prompt_height"]))
    for r in range(row, limit, -1):
        line = joined if (r == row and joined is not None) else rows[r]
        if r < row and not line.strip():
            break
        m = USER_HOST_REGEX.search(line)
        if m:
            user = m.group("u1") or m.group("u2") or m.group("u3")
            host = m.group("h1") or m.group("h2")
            return user, host
    return None, None


def prompt_user(rows, row, cfg):
    return prompt_user_host(rows, row, cfg)[0]


def prompt_start(rows, row, cfg, joined=None):
    """First row of the prompt block ending at input row `row`."""
    text = prompt_text(rows, row, cfg, joined=joined)
    if first_dir(cfg["ps1_dir_regex"], text) or not second_line(text):
        return row   # a self-contained "user@host dir $" / "bash-5.2$" prompt is one row
    header = header_dir(rows, row, cfg)
    if header:
        return header[0]
    return max(0, row - 1)


def _find_prompt_inputs(rows, cfg, wrap_width=None):
    """Return list of (start_row, end_row, match, joined_line) for each prompt input row.
    For an unwrapped prompt, start_row == end_row. For a prompt that wrapped across
    two visible rows, start_row = i, end_row = i + 1, joined_line = rows[i] + rows[i+1]."""
    prompt_re = re.compile(cfg["prompt_regex"])
    bare_re = re.compile(cfg["bare_prompt_regex"])
    inputs = []
    i = 0
    n = len(rows)
    while i < n:
        row = rows[i]
        m = prompt_re.search(row)
        if m:
            inputs.append((i, i, m, row))
            i += 1
            continue
        bm = bare_re.match(row)
        if bm and i > 0:
            hdr = header_dir(rows, i, cfg, prompt_re=prompt_re)
            if hdr and _is_bare_header(rows[hdr[0]]):
                inputs.append((i, i, bm, row))
                i += 1
                continue
        # Wrapped long single-line prompt (e.g. long hostname/path split across 2 rows)
        if i + 1 < n and row and rows[i + 1]:
            is_full = (wrap_width is None and len(row) >= 40) or (
                wrap_width is not None and display_width(row) >= wrap_width
            )
            if is_full and not prompt_re.search(rows[i + 1]):
                joined = row + rows[i + 1]
                jm = prompt_re.search(joined)
                if jm and jm.start() < len(row) < jm.end():
                    inputs.append((i, i + 1, jm, joined))
                    i += 2
                    continue
        i += 1
    return inputs


def find_region(rows, cfg, whole_screen=False, wrap_width=None):
    """Rows holding the last command's output, plus that command and the dir
    its prompt showed. No prompt on screen → the whole screen."""
    content = [i for i, r in enumerate(rows) if r.strip()]
    if not content:
        return Region(0, 0)
    last_content = content[-1]
    inputs = _find_prompt_inputs(rows, cfg, wrap_width=wrap_width)
    if whole_screen or cfg["scope"] == "screen" or not inputs:
        if inputs:
            s_row, _, _, joined = inputs[-1]
            user, host = prompt_user_host(rows, s_row, cfg, joined=joined)
            return Region(0, last_content + 1, "", prompt_dir(rows, s_row, cfg, joined=joined), user, host)
        return Region(0, last_content + 1)

    def make_region(start, end, inp, cmd=True):
        s_row, _, m, joined = inp
        user, host = prompt_user_host(rows, s_row, cfg, joined=joined)
        return Region(
            start, end,
            command_after(joined, m) if cmd else "",
            prompt_dir(rows, s_row, cfg, joined=joined),
            user, host,
        )

    last_inp = inputs[-1]
    if last_inp[1] < last_content:
        # output after the last prompt: a command still running (tail -f, ssh login…)
        return make_region(last_inp[1] + 1, last_content + 1, last_inp)
    end = prompt_start(rows, last_inp[0], cfg, joined=last_inp[3])
    if len(inputs) < 2:
        # the previous prompt scrolled away: output from the top, current prompt's dir
        return make_region(0, end, last_inp, cmd=False)
    prev_inp = inputs[-2]
    region = make_region(prev_inp[1] + 1, end, prev_inp)
    target = _parse_cd_target(region.command) if region.command else None
    if target:
        # `cd /var/log; ls`: the output lives where the command ended: the next prompt shows it (full path),
        # else the cd target itself (a basename-only prompt)
        after = prompt_dir(rows, last_inp[0], cfg, joined=last_inp[3])
        if after and after.startswith(("/", "~")):
            region.dir = after
        elif target.startswith(("/", "~")) and "$" not in target:
            region.dir = posixpath.normpath(target) if target.startswith("/") else target
    return region


# ---------------------------------------------------------------------------
# remote PWD inference (terminal title + scrollback pwd/cd tracker)


CD_ERROR_RE = re.compile(r"no such file|not a directory|permission denied|cannot|invalid|failed", re.I)
SHELL_WRAPPERS = {"sudo", "doas", "command", "builtin", "time", "nohup", "nice", "ionice"}
ABS_DIR_PATTERNS = [
    r":(?P<dir>(?:~(?:/[^\s\])$#%>❯]*)?|/[^\s\])$#%>❯]*))",
    r"\[(?P<dir>(?:~(?:/[^\s\]]*)?|/[^\s\]]*))\]",
    r"(?:^|[\s(])(?P<dir>(?:~(?:/[^\s\])$#%>❯]*)?|/[^\s\])$#%>❯]*))",
]


def _dir_matches_shown(candidate, shown):
    """True if full path `candidate` is consistent with a partial/basename `shown`."""
    if not shown:
        return True
    if shown == "~":
        return candidate == "~" or candidate.startswith(("/home/", "/Users/", "/root"))
    cleaned = shown.lstrip("…").strip("/")
    if not cleaned:
        return candidate == "/"
    cand = candidate.rstrip("/")
    if cand == "/" + cleaned or cand.endswith("/" + cleaned):
        return True
    # fish-style abbreviation (e.g. ~/.d/herdr vs /home/u/.dotfiles/herdr)
    s_parts = [p for p in cleaned.split("/") if p]
    c_parts = [p for p in cand.split("/") if p]
    if len(c_parts) >= len(s_parts) and c_parts[-1] == s_parts[-1]:
        return all(c.startswith(s) for c, s in zip(c_parts[-len(s_parts):], s_parts))
    return False


def title_dir(title, expected_shown=None):
    """Extract an absolute/~ path from pane.terminal_title_stripped (e.g. 'u@h:/var/log')."""
    if not title:
        return None
    # Ignore editor/ssh titles that mention a file path rather than the shell's cwd
    if re.match(r"^\s*(?:n?vim?|vi|less|more|man|tail|cat|nano|emacs)\b", title):
        return None
    d = first_dir(ABS_DIR_PATTERNS, title)
    if not d:
        return None
    if expected_shown and not _dir_matches_shown(d, expected_shown):
        return None
    return d


def _parse_cd_target(cmd):
    """Return the target directory of a `cd` command, or None if not a simple `cd`."""
    # Take the last cd in a chain like `cd /a && ls` or plain `cd /a`
    parts = re.split(r"\s*(?:&&|;)\s*", cmd.strip())
    targets = []
    for part in parts:
        try:
            words = shlex.split(part)
        except ValueError:
            words = part.split()
        if not words or words[0] != "cd":
            continue
        args = [w for w in words[1:] if w not in ("-L", "-P", "--")]
        if not args:
            targets.append("~")
        elif len(args) == 1 and args[0] != "-":
            targets.append(args[0])
        else:
            return None
    return targets[-1] if targets else None


def _apply_cd(cur_dir, target, home):
    if target == "~" or target.startswith("~/"):
        return expand_home(target, home)
    if target.startswith("/"):
        return posixpath.normpath(target)
    if cur_dir:
        base = expand_home(cur_dir, home)
        if base.startswith(("/", "~")):
            return posixpath.normpath(posixpath.join(base, target))
    return None


def track_scrollback(rows, cfg):
    """Scan recent unwrapped scrollback to learn:
      - tracked_dir: absolute/~ dir at the prompt that produced the last output
      - remote_home: remote user's $HOME learned from a `pwd` under a `~` prompt
      - last_command / last_dir / last_user / last_host: metadata for the last output
    """
    content = [i for i, r in enumerate(rows) if r.strip()]
    if not content:
        return {}
    last_content = content[-1]
    inputs = _find_prompt_inputs(rows, cfg)
    if not inputs:
        return {}

    # Which prompt produced the last output?
    if inputs[-1][1] < last_content:
        target_idx = len(inputs) - 1
    elif len(inputs) >= 2:
        target_idx = len(inputs) - 2
    else:
        target_idx = 0

    cur_dir = None
    remote_home = None
    prev_host = None
    dir_at_target = None
    home_at_target = None
    meta = {}

    for idx, inp in enumerate(inputs):
        s_row, e_row, m, joined = inp
        cmd = command_after(joined, m)
        p_dir = prompt_dir(rows, s_row, cfg, joined=joined)
        p_user, p_host = prompt_user_host(rows, s_row, cfg, joined=joined)

        # Reset tracked state when hopping hosts
        if p_host and prev_host and p_host != prev_host:
            cur_dir = None
            remote_home = None
        if p_host:
            prev_host = p_host

        if p_user == "root":
            remote_home = "/root"

        # Update cur_dir from prompt if prompt gives an absolute or ~ path
        if p_dir and p_dir.startswith("/"):
            cur_dir = posixpath.normpath(p_dir)
        elif p_dir and (p_dir == "~" or p_dir.startswith("~/")):
            cur_dir = expand_home(p_dir, remote_home)
        elif p_dir and cur_dir and not _dir_matches_shown(cur_dir, p_dir):
            cur_dir = None

        if idx == target_idx:
            dir_at_target = cur_dir
            home_at_target = remote_home
            meta = {"command": cmd, "dir": p_dir, "user": p_user, "host": p_host}

        # Inspect this command's output (up to the next prompt) to track `pwd` and `cd`
        next_start = prompt_start(rows, inputs[idx + 1][0], cfg, joined=inputs[idx + 1][3]) if idx + 1 < len(inputs) else last_content + 1
        out_lines = [rows[r].strip() for r in range(e_row + 1, next_start) if rows[r].strip()]

        first_word = _strip_wrappers(cmd.split())[0] if cmd.split() else ""
        if first_word in cfg["remote_commands"] or first_word in ("su",):
            cur_dir = None
            remote_home = None
            continue

        if first_word == "pwd" and len(out_lines) == 1 and out_lines[0].startswith("/"):
            pwd_val = posixpath.normpath(out_lines[0])
            cur_dir = pwd_val
            # Learn remote_home if prompt showed ~ or ~/sub
            if p_dir == "~":
                remote_home = pwd_val
            elif p_dir and p_dir.startswith("~/"):
                suffix = p_dir[1:]  # "/sub"
                if pwd_val.endswith(suffix):
                    remote_home = pwd_val[:-len(suffix)] or "/"
            if idx == target_idx:
                dir_at_target = cur_dir
                home_at_target = remote_home
            continue

        cd_target = _parse_cd_target(cmd)
        if cd_target and not any(CD_ERROR_RE.search(line) for line in out_lines):
            new_dir = _apply_cd(cur_dir, cd_target, remote_home)
            if new_dir:
                cur_dir = new_dir

    # If the prompt right after target_idx has an absolute dir and target_idx didn't change dirs
    if not dir_at_target and target_idx + 1 < len(inputs) and not _parse_cd_target(meta.get("command", "")):
        after_inp = inputs[target_idx + 1]
        after_dir = prompt_dir(rows, after_inp[0], cfg, joined=after_inp[3])
        if after_dir and after_dir.startswith(("/", "~")) and _dir_matches_shown(after_dir, meta.get("dir")):
            dir_at_target = expand_home(after_dir, home_at_target)

    meta["tracked_dir"] = dir_at_target
    meta["remote_home"] = home_at_target
    return meta


# ---------------------------------------------------------------------------
# token / path / net / id / line extraction


LONG_LS = re.compile(r"^[-bcdlpsDl][rwxsStT-]{9}[@+.]?\s")
PATH_CHARS = re.compile(r"^[\w.~@%+#/,=-]+$")
FILE_EXT = re.compile(r"^[\w@%+~-][\w.@%+~-]*\.[A-Za-z][A-Za-z0-9_]{0,9}$")
ROTATED_FILE = re.compile(
    r"^[\w@%+~-][\w.@%+~-]*\.(?:log|txt|conf|cfg|ini|json|ya?ml|xml|csv|sql|out|err|pid|bak|old|gz|bz2|xz|zst|tar|zip|dump|core)(?:\.[\w-]+)+$",
    re.I,
)
LINE_COL = re.compile(r":\d+(?=:|$)")
PIPE_OPS = {"|", "&&", "||", ";", "&", ">", ">>", "2>", "2>&1", "<"}

# Mode 2 (net): URLs, IPv4[:port][/cidr], host.tld:port, emails
NET_RE = re.compile(
    r"\b(?:https?|ftp|s3|gs|ssh|git|tcp|udp|ws|wss)://[^\s'\"<>)\]}]+"
    r"|\b(?:\d{1,3}\.){3}\d{1,3}(?::\d{1,5}|/\d{1,2})?\b"
    r"|\b[\w.-]+@[\w.-]+\.[A-Za-z]{2,}\b"
    r"|\b(?:[a-zA-Z0-9-]+\.)+[a-zA-Z]{2,}:\d{1,5}\b"
)
# Mode 3 (ids): UUIDs, git SHAs, AWS/cloud/k8s IDs, quoted strings
ID_RE = re.compile(
    r"\b[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\b"
    r"|\barn:[^\s'\"<>)\]}]+"
    r"|\b(?:i|vol|sg|vpc|subnet|ami|eni|snap|igw|rtb|nat)-[0-9a-f]{8,17}\b"
    r"|\b[0-9a-f]{7,40}\b"
    r"|\"([^\"\n]{2,120})\""
    r"|'([^'\n]{2,120})'"
)


def _strip_wrappers(words):
    """Strip leading sudo/doas/env/time/command wrappers from a command's words."""
    i = 0
    while i < len(words):
        w = os.path.basename(words[i])
        if w in SHELL_WRAPPERS:
            i += 1
            # skip short flags to sudo/nice (e.g. sudo -u root -E)
            while i < len(words) and words[i].startswith("-"):
                flag = words[i]
                i += 1
                if flag in ("-u", "-g", "-n", "-h", "-C", "-T") and i < len(words):
                    i += 1
            continue
        if w == "env" or ("=" in words[i] and not words[i].startswith(("/", ".", "-"))):
            i += 1
            continue
        break
    return words[i:]


def _first_pipeline_words(command):
    """Words of the command that makes the output: the first of its pipeline (stopping at |, >), in a chain
    (`cd /var/log; ls -1`, `cd x && ls`) the last command that isn't a cd."""
    segments = [seg.split() for seg in re.split(r"\s*(?:&&|\|\||;)\s*", command.strip())]
    segments = [w for w in segments if w and w[0] not in ("cd", "pushd", "popd")] or segments[-1:] or [[]]
    words = []
    for tok in segments[-1]:
        if tok in PIPE_OPS or tok.startswith((">", "|", ";", "&")):
            break
        words.append(tok)
    return _strip_wrappers(words)


def tokens(rows, region, wrap_width=None):
    """Whitespace-separated tokens as (text, [(row, start, end)]). A token that
    runs into the right edge of a full row continues on the next row (a path
    the terminal wrapped)."""
    out = []
    carry = None
    for r in range(region.start, region.end):
        row = rows[r]
        found = list(re.finditer(r"\S+", row))
        for i, m in enumerate(found):
            text, spans = m.group(), [(r, m.start(), m.end())]
            if carry and i == 0 and m.start() == 0:
                text, spans = carry[0] + text, carry[1] + spans
            elif carry:
                out.append(carry)
            carry = None
            wraps = (wrap_width and i == len(found) - 1 and m.end() == len(row)
                     and display_width(row) >= wrap_width and r + 1 < region.end)
            if wraps:
                carry = (text, spans)
            else:
                out.append((text, spans))
        if carry and not found:
            out.append(carry)
            carry = None
    if carry:
        out.append(carry)
    return out


def trim(text, ls_context):
    """Strip quotes/brackets/punctuation, `key=`, `:line:col` and ls -F
    markers. Returns (lo, hi) of the path inside `text`."""
    lo, hi = 0, len(text)
    while lo < hi and text[lo] in "'\"([{<`":
        lo += 1
    while hi > lo and (text[hi - 1] in "'\")]}>`,;:" or   # "…", (x). x:
                       (text[hi - 1] == "." and hi - lo > 1 and text[hi - 2] not in "./")):
        hi -= 1
    if "=" in text[lo:hi]:
        lo = text.rindex("=", lo, hi) + 1
    m = LINE_COL.search(text, lo, hi)
    if m and m.start() > lo:
        hi = m.start()   # grep / compiler "path:12:3: …"
    if ls_context:
        while hi > lo and text[hi - 1] in "*@=|":
            hi -= 1
    return lo, hi


def slice_spans(spans, lo, hi):
    """Narrow [(row, start, end)] to the characters lo..hi of their joined text."""
    out, pos = [], 0
    for row, start, end in spans:
        a, b = max(lo, pos), min(hi, pos + end - start)
        if a < b:
            out.append((row, start + a - pos, start + b - pos))
        pos += end - start
    return out


def is_path(tok, bare_ok, cfg, exists_base=None):
    if not tok or not re.search(r"\w", tok) or not PATH_CHARS.match(tok):
        return False
    if re.search(cfg["ignore_regex"], tok):
        return False
    if "/" in tok and not tok.startswith(("/", "~", ".")) and \
            all(len(part) < 2 for part in tok.split("/")):
        return False   # "y/N", "a/b": prose, not paths
    if "/" in tok or FILE_EXT.match(tok) or ROTATED_FILE.match(tok) or bare_ok:
        return True
    return bool(exists_base) and os.path.exists(os.path.join(exists_base, tok))


def expand_home(path, home):
    if home and (path == "~" or path.startswith("~/")):
        return home + path[1:]
    return path


def remote_home_for(region, cfg, learned_home=None):
    if learned_home:
        return learned_home
    if region.user == "root":
        return "/root"
    tmpl = cfg.get("remote_home_template") or ""
    if tmpl and region.user:
        return tmpl.format(user=region.user)
    return None


def absolute_dir(shown, local_cwd, home, fallback_dir=None):
    """The dir the prompt showed, as a full path when it can be known.
    local_cwd is the shell's cwd for a local pane, None over ssh (where prompt,
    terminal title, and scrollback pwd/cd tracking supply the dir)."""
    if local_cwd is None:
        if shown and shown.startswith(("/", "~")):
            return posixpath.normpath(expand_home(shown, home)) if shown.startswith("/") or home else shown
        if fallback_dir and fallback_dir.startswith(("/", "~")) and _dir_matches_shown(fallback_dir, shown):
            return posixpath.normpath(expand_home(fallback_dir, home)) if fallback_dir.startswith("/") or home else fallback_dir
        return None
    if not shown:
        return local_cwd   # a prompt without a dir ("bash-5.2$"): the shell's cwd
    full = expand_home(shown, home)
    if full.startswith("/") and os.path.isdir(full):
        return posixpath.normpath(full)
    # only part of the path: starship's truncated "a/b/proj", fish's
    # "~/.d/herdr", "…/x", "[bob@box proj]$". The shell may have cd'd since
    # (`cd ..`, `cd sub`), so place it against the cwd and its parents.
    parts = [p for p in full.split("/") if p and p != "…"]
    if parts and parts[0].startswith("…"):
        parts[0] = parts[0][1:]
    cwd = local_cwd.rstrip("/").split("/")
    if not parts:
        return full if full.startswith("/") else None

    def fits(real):
        # every shown part is (fish: abbreviates) its real part, the last one whole
        if full.startswith("/") and len(real) != len(parts) + 1:
            return False
        tail = real[-len(parts):]
        return (len(real) > len(parts) and tail[-1] == parts[-1]
                and all(r.startswith(p) for r, p in zip(tail, parts)))

    for n in range(len(cwd), 1, -1):   # the cwd, then each parent
        if fits(cwd[:n]):
            return "/".join(cwd[:n])
    for i in range(len(cwd) - 1, 0, -1):   # a dir beside/below: anchor its first part
        if cwd[i] == parts[0]:
            candidate = "/".join(cwd[:i] + parts)
            if os.path.isdir(candidate):
                return candidate
    return full if full.startswith("/") else None


def resolve(tok, base, home, cfg, force_abs=None):
    """What to copy: as seen, or (use_ps1) the full path under the prompt's dir."""
    use_ps1 = cfg["use_ps1"] if force_abs is None else force_abs
    if not use_ps1:
        return tok
    tok = expand_home(tok, home)
    if base and not tok.startswith(("/", "~")):
        slash = tok.endswith("/")
        tok = posixpath.normpath(posixpath.join(base, tok))
        if slash and not tok.endswith("/"):
            tok += "/"
    return tok


def compute_base(region, cfg, local_cwd=None, title=None, scroll_meta=None):
    """Resolve (base_dir, home) for `region` using local cwd or remote fallbacks."""
    scroll_meta = scroll_meta or {}
    if local_cwd:
        home = os.path.expanduser("~")
        return absolute_dir(region.dir, local_cwd, home), home
    home = remote_home_for(region, cfg, learned_home=scroll_meta.get("remote_home"))
    fallback = scroll_meta.get("tracked_dir") or title_dir(title, expected_shown=region.dir)
    base = absolute_dir(region.dir, None, home, fallback_dir=fallback)
    return base, home


def find_paths(rows, region, cfg, local_cwd=None, wrap_width=None,
               title=None, scroll_meta=None, force_abs=None):
    """local_cwd: the pane's cwd when it is a local shell (not ssh…)."""
    base, home = compute_base(region, cfg, local_cwd=local_cwd, title=title, scroll_meta=scroll_meta)
    exists_base = base if cfg["check_exists"] and local_cwd and base and os.path.isdir(base) else None
    words = _first_pipeline_words(region.command)
    ls_context = bool(words) and os.path.basename(words[0]) in cfg["list_commands"]
    row_dir = listed_dirs(rows, region, words) if ls_context else {}
    long_rows = {r for r in range(region.start, region.end) if LONG_LS.match(rows[r])}
    # ls -l: always treat LONG_LS rows as long-listing (even when the `ls` prompt scrolled off!)
    name_tokens = {}
    if long_rows:
        for r in long_rows:
            found = list(re.finditer(r"\S+", rows[r]))
            texts = [m.group() for m in found]
            idx = texts.index("->") - 1 if "->" in texts else len(texts) - 1
            name_tokens[r] = found[idx].start()

    hits = []
    for text, spans in tokens(rows, region, wrap_width):
        row, start = spans[0][0], spans[0][1]
        if long_rows:
            bare_ok = name_tokens.get(row) == start
        else:
            bare_ok = ls_context
        lo, hi = trim(text, ls_context or bool(long_rows))
        tok = text[lo:hi]
        if is_path(tok, bare_ok, cfg, exists_base):
            path, listed = tok, row_dir.get(row)
            if listed and "/" not in tok.rstrip("/") and tok != posixpath.basename(listed.rstrip("/")):
                path = posixpath.join(listed, tok)
            resolved = resolve(path, base, home, cfg, force_abs=force_abs)
            hits.append(Hit(tok, resolved, slice_spans(spans, lo, hi), raw=tok))
    return hits


def find_net(rows, region):
    """Find URLs, IPs, host:ports, and emails in `region`."""
    hits = []
    for r in range(region.start, region.end):
        row = rows[r]
        for m in NET_RE.finditer(row):
            s = m.group().rstrip(".,;:")
            if s:
                hits.append(Hit(s, s, [(r, m.start(), m.start() + len(s))]))
    return hits


def find_ids(rows, region):
    """Find UUIDs, SHAs, cloud resource IDs, and quoted strings in `region`."""
    hits = []
    for r in range(region.start, region.end):
        row = rows[r]
        for m in ID_RE.finditer(row):
            inner = m.group(1) or m.group(2)
            copy = inner if inner is not None else m.group()
            hits.append(Hit(m.group(), copy, [(r, m.start(), m.end())]))
    return hits


def find_lines(rows, region):
    """Hint every non-empty line in `region`."""
    hits = []
    for r in range(region.start, region.end):
        row = rows[r]
        stripped = row.strip()
        if not stripped:
            continue
        start = len(row) - len(row.lstrip())
        end = start + len(stripped)
        hits.append(Hit(stripped, stripped, [(r, start, end)]))
    return hits


LS_HEADER = re.compile(r"^(\S.*):$")


def listed_dirs(rows, region, words):
    """Row → the dir an ls-style listing shows there: `ls DIR` (one plain
    argument), then each "DIR:" header of `ls A B`. fd/find print paths
    already relative to the cwd."""
    if not words or os.path.basename(words[0]) in ("fd", "find", "tree"):
        return {}
    # Skip options that consume a separate argument (e.g. -I pattern, -w 80, -T 4)
    args = []
    i = 1
    while i < len(words):
        w = words[i]
        if w in ("-I", "-w", "-T", "--ignore", "--hide", "--width", "--time-style", "--sort", "--color"):
            i += 2
            continue
        if not w.startswith("-"):
            args.append(w)
        i += 1
    current = args[0] if len(args) == 1 and not re.search(r"[*?\[{]", args[0]) else None
    out = {}
    for r in range(region.start, region.end):
        m = LS_HEADER.match(rows[r])
        if m:
            current = m.group(1)   # the header itself is relative to the prompt dir
            continue
        out[r] = current
    return out


def hint_labels(n, alphabet):
    """n prefix-free labels: single letters while they last, then pairs."""
    a = list(alphabet)
    if n <= len(a):
        return a[:n]
    p = 1
    while p < len(a) and (len(a) - p) + p * len(a) < n:
        p += 1
    singles, prefixes = a[:len(a) - p], a[len(a) - p:]
    return (singles + [x + y for x in prefixes for y in a])[:n]


def assign_labels(hits, alphabet):
    """One label per distinct copy text; the path nearest the prompt gets the
    first (easiest) letter. Hits past the label supply are dropped."""
    order = []
    for hit in sorted(hits, key=lambda h: (h.spans[-1][0], h.spans[-1][1]), reverse=True):
        if hit.copy not in order:
            order.append(hit.copy)
    labels = dict(zip(order, hint_labels(len(order), alphabet)))
    kept = []
    for hit in hits:
        if hit.copy in labels:
            hit.label = labels[hit.copy]
            kept.append(hit)
    return kept


# ---------------------------------------------------------------------------
# overlay


def sgr_color(value, ground):
    value = str(value)
    if value.startswith("#") and len(value) == 7:
        r, g, b = (int(value[i:i + 2], 16) for i in (1, 3, 5))
        return f"{ground}8;2;{r};{g};{b}"
    return f"{ground}8;5;{int(value)}"


def read_keys(fd):
    """One read of key bytes (a lone ESC is the Esc key)."""
    return os.read(fd, 64).decode(errors="ignore")


MODES = {"1": "paths", "2": "net", "3": "ids", "4": "lines"}


class Overlay:
    def __init__(self, rows, region, hits, ctx, cfg, recompute=None,
                 base=None, whole_screen=False, use_abs=None, mode="paths", on_first_draw=None):
        self.rows, self.region, self.hits, self.cfg = rows, region, hits, cfg
        self.rect, self.area = ctx["rect"], ctx["area"]
        self.recompute = recompute
        self.base = base
        self.whole_screen = whole_screen
        self.use_abs = cfg["use_ps1"] if use_abs is None else use_abs
        self.mode = mode
        self.typed = ""
        self.paste_picked = False
        self.marks = []             # copied texts marked in multi mode, in marking order
        self.multi = False          # Space toggles: a completed label marks/unmarks instead of picking
        self.picked_texts = []      # what the finishing key chose (marks + hit)
        self.result = None          # the finishing Hit (its .copy is the newline-joined picked_texts)
        self.cancelled = False
        self.on_first_draw = on_first_draw
        self.on_pick = None
        st = cfg["style"]
        self.s_dim = f"\x1b[{sgr_color(st['dim_fg'], 3)}m"
        self.s_match = f"\x1b[1;{sgr_color(st['match_fg'], 3)}m"
        self.s_hint = f"\x1b[1;{sgr_color(st['hint_fg'], 3)};{sgr_color(st['hint_bg'], 4)}m"
        self.s_status = f"\x1b[{sgr_color(st['status_fg'], 3)};{sgr_color(st['status_bg'], 4)}m"
        self.s_mark = f"\x1b[1;{sgr_color(st['mark_fg'], 3)};{sgr_color(st['mark_bg'], 4)}m"
        self.s_marked = f"\x1b[1;{sgr_color(st['mark_bg'], 3)}m"
        self.status_text = self.status_short = ""

    def live(self):
        return [h for h in self.hits if h.label.startswith(self.typed)]

    def styled_row(self, r):
        row = self.rows[r]
        base = "" if self.region.start <= r < self.region.end else self.s_dim
        styles = [base] * len(row)
        chars = list(row)
        taken = set()   # cells inside any visible hit span: a long label may not spill onto them
        shown = []
        for hit in self.hits:
            marked = hit.copy in self.marks
            if not marked and not hit.label.startswith(self.typed):
                continue
            shown.append((hit, marked))
            for hr, a, b in hit.spans:
                if hr == r:
                    taken.update(range(a, b))
        for hit, marked in shown:
            for i, (hr, a, b) in enumerate(hit.spans):
                if hr != r:
                    continue
                for c in range(a, b):
                    styles[c] = self.s_marked if marked else self.s_match
                if i == 0:
                    # the whole label, spilling over the cells after a short span ("a" + "b" of a pair "ab")
                    # unless another hit sits there; replaces cell for cell, so the row stays aligned
                    for k, ch in enumerate(hit.label):
                        c = a + k
                        if k >= b - a and c in taken:
                            break
                        while len(chars) <= c:
                            chars.append(" ")
                            styles.append(base)
                        chars[c] = ch
                        styles[c] = self.s_mark if marked else self.s_hint
        out, cur = [], None
        for ch, style in zip(chars, styles):
            if style != cur:
                out.append("\x1b[0m" + style)
                cur = style
            out.append(ch)
        return "".join(out) + "\x1b[0m"

    def status_pos(self):
        """(row, col, width), 1-based, of free space outside the source pane,
        falling back to bottom-right inside a full-tab pane."""
        rect, area = self.rect, self.area
        if rect["y"] + rect["height"] < area["height"]:
            return area["height"], 1, area["width"]
        if rect["y"] > 0:
            return 1, 1, area["width"]
        if rect["x"] > 0:
            return area["height"], 1, rect["x"]
        if rect["x"] + rect["width"] < area["width"]:
            right = rect["x"] + rect["width"]
            return area["height"], right + 1, area["width"] - right
        # full-tab pane: after the text on its last row, else bottom-right overlay
        last = self.rows[rect["height"] - 1] if len(self.rows) >= rect["height"] else ""
        col = display_width(last) + 3
        if rect["width"] - col >= len(self.status_text) + 2:
            return rect["height"], col, rect["width"] - col
        width = min(rect["width"], len(self.status_text) + 2)
        return rect["height"], max(1, rect["width"] - width + 1), width

    def draw(self):
        out = ["\x1b[H\x1b[2J"]
        for r in range(min(len(self.rows), self.rect["height"])):
            out.append(f"\x1b[{self.rect['y'] + r + 1};{self.rect['x'] + 1}H")
            out.append(self.styled_row(r))
        pos = self.status_pos()
        if pos and self.status_text:
            row, col, width = pos
            text = f" {self.status_text} "
            if len(text) > width:
                text = f" {self.status_short} "
            text = text[:max(0, width)]
            out.append(f"\x1b[{row};{col}H{self.s_status}{text}\x1b[0m")
        sys.stdout.write("".join(out))
        sys.stdout.flush()
        if self.on_first_draw:
            callback, self.on_first_draw = self.on_first_draw, None
            callback()

    def _refresh(self):
        if not self.recompute:
            return
        self.region, self.hits, self.base = self.recompute(self.mode, self.whole_screen, self.use_abs)
        self.typed = ""
        self.paste_picked = False

    def paste_text(self):
        """What a Shift pick types into the pane: one text raw, several shell-quoted on one line."""
        return " ".join(shlex.quote(t) for t in self.picked_texts) if len(self.picked_texts) > 1 else self.picked_texts[0]

    def finish(self, hit):
        """Plain/Shift pick (or Enter with hit=None): the marks plus the hit, in marking order, are the answer."""
        texts = list(self.marks)
        if hit is not None and hit.copy not in texts:
            texts.append(hit.copy)
        self.picked_texts = texts
        self.result = Hit("\n".join(texts), "\n".join(texts)) if len(texts) > 1 or hit is None else hit
        if self.on_pick:
            self.on_pick(self.result)
        return True

    def toggle_mark(self, hit):
        if hit.copy in self.marks:
            self.marks.remove(hit.copy)
        else:
            self.marks.append(hit.copy)

    def feed(self, data):
        """Handle one read of key bytes. True = finished (self.result is the pick, None if cancelled)."""
        if data in ("\x1b", "\x03", "\x1b\x1b"):
            log(f"closed: key {data!r}")
            self.cancelled = True
            return True
        i = 0
        while i < len(data):
            ch = data[i]
            i += 1
            if ch == "\x1b":
                # ESC [ … / ESC O x are arrow keys etc. (ignored); any other ESC x is skipped too
                nxt = data[i:i + 1]
                if nxt == "[":
                    i += 1
                    while i < len(data) and not ("@" <= data[i] <= "~"):
                        i += 1
                    i += 1
                elif nxt == "O" and i + 1 < len(data):
                    i += 2
                else:
                    i += 1
                continue
            if self.key(ch):
                return True
        return False

    def key(self, ch):
        """One key. True = finished."""
        if ch in ("\x7f", "\x08"):
            self.typed = self.typed[:-1]
            if not self.typed:
                self.paste_picked = False
            return False
        if ch in ("\r", "\n"):
            return self.finish(None) if self.multi and self.marks else False
        if ch == " ":
            self.typed, self.paste_picked = "", False
            if not self.multi:
                self.multi = True
            elif self.marks:
                return self.finish(None)
            else:
                self.multi = False
            return False
        if ch == "\t" and self.recompute:
            self.whole_screen = not self.whole_screen
            self._refresh()
            return False
        if ch == "/" and self.recompute and self.mode == "paths":
            self.use_abs = not self.use_abs
            self._refresh()
            return False
        if ch == "." and (self.base or self.region.dir):
            return self.finish(Hit(self.base or self.region.dir, self.base or self.region.dir))
        if ch in MODES and self.recompute:
            self.mode = MODES[ch]
            self._refresh()
            return False
        low = ch.lower()
        if not any(h.label.startswith(self.typed + low) for h in self.hits):
            return False
        self.typed += low
        if ch.isupper():
            self.paste_picked = True
        picked = [h for h in self.hits if h.label == self.typed]
        if not picked:
            return False
        if self.multi and not self.paste_picked:   # multi mode: mark/unmark and go on (Shift finishes)
            self.toggle_mark(picked[0])
            self.typed = ""
            return False
        return self.finish(picked[0])

    def run(self, on_pick=None):
        """Hint loop → the picked Hit, or None (Esc, Ctrl-C, timeout).
        on_pick(hit) runs the moment a pick completes; the overlay then exits."""
        self.on_pick = on_pick
        fd = sys.stdin.fileno()
        saved = termios.tcgetattr(fd)
        wake_r, wake_w = os.pipe()

        def on_resize(*_):
            # herdr sizes the overlay a few times while opening it: just redraw
            os.write(wake_w, b"x")

        signal.signal(signal.SIGWINCH, on_resize)
        tty.setraw(fd)
        sys.stdout.write("\x1b[?1049h\x1b[?25l")
        timeout = self.cfg["timeout_ms"] / 1000
        try:
            self.draw()
            deadline = time.monotonic() + timeout
            while True:
                left = deadline - time.monotonic()
                if left <= 0:
                    log("closed: timeout")
                    return None
                ready, _, _ = select.select([fd, wake_r], [], [], left)
                if wake_r in ready:
                    os.read(wake_r, 64)
                    self.draw()
                if fd not in ready:
                    continue
                data = read_keys(fd)
                deadline = time.monotonic() + timeout
                if self.feed(data):
                    return self.result
                self.update_status()
                self.draw()
        finally:
            sys.stdout.write("\x1b[0m\x1b[?25h\x1b[?1049l")
            sys.stdout.flush()
            termios.tcsetattr(fd, termios.TCSADRAIN, saved)

    def update_status(self):
        n = len({h.copy for h in self.live()})
        where = self.base or self.region.dir or "?"
        scope_tag = "all" if self.whole_screen else "out"
        parts = [f"{self.mode}({n})", scope_tag]
        if self.multi:
            parts.insert(1, f"multi marked({len(self.marks)})")
        if self.mode == "paths":
            parts.append("abs" if self.use_abs else "raw")
        parts.append(where)
        self.status_short = " ".join(parts[:-1] + ["tab:all /:raw .:pwd 1-4:mode space:multi SHIFT:paste"])   # no dir, tight: for narrow panes
        if self.typed:
            parts.append(f"[{self.typed}]")
        parts.append("tab:all /:raw .:pwd 1-4:mode space:multi SHIFT:paste")
        self.status_text = " · ".join(parts)


def copy_text(text):
    try:
        subprocess.run(["pbcopy"], input=text.encode(), check=True)
    except (FileNotFoundError, subprocess.CalledProcessError):
        import base64
        sys.stdout.write(f"\x1b]52;c;{base64.b64encode(text.encode()).decode()}\x07")
        sys.stdout.flush()


_TOAST_JXA = r"""
ObjC.import('Cocoa');
function run(argv) {
  var msg = argv[0] || 'Copied';
  var app = $.NSApplication.sharedApplication;
  app.setActivationPolicy($.NSApplicationActivationPolicyProhibited);

  var label = $.NSTextField.labelWithString(msg);
  label.setFont($.NSFont.systemFontOfSizeWeight(13, $.NSFontWeightMedium));
  label.setTextColor($.NSColor.colorWithSRGBRedGreenBlueAlpha(0.75, 0.79, 0.96, 1.0));
  label.setLineBreakMode($.NSLineBreakByTruncatingMiddle);
  label.sizeToFit;
  var padX = 14, padY = 7;
  var textW = Math.min(Math.max(label.frame.size.width, 80), 500);
  var textH = label.frame.size.height;
  var w = textW + padX * 2, h = textH + padY * 2;
  label.setFrame($.NSMakeRect(padX, padY, textW, textH));

  var mouse = $.NSEvent.mouseLocation;
  var screen = $.NSScreen.mainScreen;
  var screens = $.NSScreen.screens;
  for (var i = 0; i < screens.count; i++) {
    var s = screens.objectAtIndex(i);
    var f = s.frame;
    if (mouse.x >= f.origin.x && mouse.x <= f.origin.x + f.size.width &&
        mouse.y >= f.origin.y && mouse.y <= f.origin.y + f.size.height) {
      screen = s;
      break;
    }
  }
  var vf = screen.visibleFrame;
  var x = vf.origin.x + (vf.size.width - w) / 2;
  var y = vf.origin.y + 44;

  var mask = $.NSWindowStyleMaskBorderless | $.NSWindowStyleMaskNonactivatingPanel;
  var panel = $.NSPanel.alloc.initWithContentRectStyleMaskBackingDefer(
    $.NSMakeRect(x, y, w, h), mask, $.NSBackingStoreBuffered, false
  );
  panel.setOpaque(false);
  panel.setBackgroundColor($.NSColor.clearColor);
  panel.setHasShadow(true);
  panel.setIgnoresMouseEvents(true);
  panel.setLevel($.NSFloatingWindowLevel);
  panel.setCollectionBehavior(
    $.NSWindowCollectionBehaviorCanJoinAllSpaces |
    $.NSWindowCollectionBehaviorStationary |
    $.NSWindowCollectionBehaviorIgnoresCycle
  );

  var bg = $.NSView.alloc.initWithFrame($.NSMakeRect(0, 0, w, h));
  bg.setWantsLayer(true);
  bg.layer.setCornerRadius(10);
  bg.layer.setMasksToBounds(true);
  bg.layer.setBackgroundColor($.NSColor.colorWithSRGBRedGreenBlueAlpha(0.10, 0.11, 0.15, 0.92).CGColor);
  bg.layer.setBorderWidth(1);
  bg.layer.setBorderColor($.NSColor.colorWithSRGBRedGreenBlueAlpha(0.48, 0.64, 0.97, 0.45).CGColor);
  bg.addSubview(label);

  panel.setContentView(bg);
  panel.orderFrontRegardless;
  $.NSRunLoop.currentRunLoop.runUntilDate($.NSDate.dateWithTimeIntervalSinceNow(1.3));
}
"""


def toast(title):
    """Compact borderless macOS HUD pill at bottom-center for 1.3 s (non-activating, click-through)."""
    try:
        subprocess.Popen(
            ["osascript", "-l", "JavaScript", "-e", _TOAST_JXA, "--", title],
            stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
            start_new_session=True,
        )
    except Exception as e:  # a toast is never worth failing the copy for
        log(f"toast: {e}")


def _read_scrollback(pane_id, cfg):
    try:
        return read_rows(True, int(cfg.get("scrollback_lines", 400)))
    except Exception as e:
        log(f"scrollback: {e}")
        return []


def needs_scrollback(region, cfg, local, whole_screen, title):
    """Only the scrollback can add what the screen lacks: the command that scrolled off the top
    (local or remote), or the dir of a remote pane whose prompt doesn't show an absolute one."""
    if not whole_screen and not region.command:
        return True
    if local:
        return False
    base, _ = compute_base(region, cfg, local_cwd=None, title=title)
    return not (base and base.startswith("/"))


def overlay_setup(ctx, cfg, read_scrollback=_read_scrollback):
    """The overlay's state from the context rex/init.lua gathered (no rex call unless read_scrollback runs, lazily).
    -> (rows, build, region, hits, base, whole, local_cwd, ctx)"""
    cols, lines = os.get_terminal_size()
    # the float is exactly the pane: its terminal is the pane, rows go at 0,0
    ctx["area"] = {"x": 0, "y": 0, "width": cols, "height": lines}
    ctx["rect"] = {"x": 0, "y": 0, "width": min(ctx["columns"], cols), "height": min(ctx["rows"], lines)}
    rows = [r.rstrip() for r in (ctx.get("screen") or "").split("\n")]
    # more rows than the pane (format also returned scrollback): the pane shows the last ones, prompt included
    rows = rows[-ctx["rect"]["height"]:] if len(rows) > ctx["rect"]["height"] else rows
    wrap_width = max(1, ctx["columns"])
    # an unknown foreground process counts as remote: don't trust the local cwd / $HOME
    local = bool(ctx.get("process_ok")) and os.path.basename(ctx.get("argv0") or "") not in cfg["remote_commands"]
    local_cwd = ctx.get("cwd") if local else None
    title = ctx.get("title")
    agent_screen = bool(ctx.get("agent"))
    scroll = {}   # "meta" once the scrollback was read

    def build(mode, whole_screen, use_abs):
        reg = find_region(rows, cfg, whole_screen=whole_screen, wrap_width=wrap_width)
        if "meta" not in scroll and not agent_screen and needs_scrollback(reg, cfg, local, whole_screen, title):
            scroll_rows = read_scrollback(ctx["pane_id"], cfg)
            scroll["meta"] = track_scrollback(scroll_rows, cfg) if scroll_rows else {}
            ctx["sb"] = 1   # logged as sb=1: this run read the scrollback
        scroll_meta = scroll.get("meta", {})
        # If the command that produced the visible output scrolled off the top, recover it from scrollback
        if not whole_screen and not reg.command and scroll_meta.get("command"):
            reg.command = scroll_meta["command"]
            if not reg.dir and scroll_meta.get("dir"):
                reg.dir = scroll_meta["dir"]
            if not reg.user and scroll_meta.get("user"):
                reg.user = scroll_meta["user"]
        base, _ = compute_base(reg, cfg, local_cwd=local_cwd, title=title, scroll_meta=scroll_meta)
        if mode == "paths":
            raw_hits = find_paths(rows, reg, cfg, local_cwd=local_cwd, wrap_width=wrap_width,
                                  title=title, scroll_meta=scroll_meta, force_abs=use_abs)
        elif mode == "net":
            raw_hits = find_net(rows, reg)
        elif mode == "ids":
            raw_hits = find_ids(rows, reg)
        else:
            raw_hits = find_lines(rows, reg)
        return reg, assign_labels(raw_hits, cfg["alphabet"]), base

    whole = agent_screen or cfg["scope"] == "screen"
    region, hits, base = build("paths", whole, cfg["use_ps1"])
    # If last output had no paths (e.g. just ran `cd` or `clear`), auto-widen to visible screen
    if not hits and not whole:
        whole = True
        region, hits, base = build("paths", True, cfg["use_ps1"])
    return rows, build, region, hits, base, whole, local_cwd, ctx


def overlay():
    cfg = load_config()
    ctx_path = os.environ.get(CTX_ENV) or ""
    with open(ctx_path) as f:
        ctx = json.load(f)
    try:
        os.unlink(ctx_path)
    except OSError:
        pass
    global TARGET
    TARGET = (ctx["session"], ctx["pane_id"])
    rows, build, region, hits, base, whole, local_cwd, ctx = overlay_setup(ctx, cfg)
    if not hits and not (base or region.dir):
        toast("copy-path: nothing to hint on screen")
        refocus()
        return

    def first_draw():
        try:   # key press -> first draw, from the stamp file rex/init.lua touched at the key press
            ms = f" ms={(time.time() - os.stat(os.path.expanduser(STAMP)).st_mtime) * 1000:.0f}"
        except OSError:
            ms = ""
        log(f"pane={ctx['pane_id']} region={region.start}-{region.end} cmd={region.command!r} "
            f"dir={region.dir!r} base={base!r} local={bool(local_cwd)} hits={len(hits)} sb={ctx.get('sb', 0)}{ms}")

    ui = Overlay(rows, region, hits, ctx, cfg, recompute=build,
                 base=base, whole_screen=whole, use_abs=cfg["use_ps1"], mode="paths", on_first_draw=first_draw)
    ui.update_status()
    try:
        picked = ui.run(on_pick=lambda hit: copy_text(hit.copy))
    finally:
        refocus()
    if picked:
        n = len(ui.picked_texts)
        if ui.paste_picked:
            try:
                send_text(ui.paste_text())
            except Exception as e:
                log(f"send_text: {e}")
        if cfg.get("toast_copied", True):
            verb = "Pasted" if ui.paste_picked else "Copied"
            if n > 1:
                toast(f"{verb} {n} {'paths' if ui.mode == 'paths' else 'items'}")
            else:
                shown = picked.copy if len(picked.copy) <= 72 else "…" + picked.copy[-71:]
                toast(f"{verb}: {shown}")


# ---------------------------------------------------------------------------
# copy-output action (prefix+y): copy the last command's full unwrapped output


def extract_last_output(rows, cfg):
    """Return (text, command) for the last command's output in unwrapped scrollback."""
    region = find_region(rows, cfg)
    lines = rows[region.start:region.end]
    # Trim leading/trailing blank lines
    while lines and not lines[0].strip():
        lines.pop(0)
    while lines and not lines[-1].strip():
        lines.pop()
    return "\n".join(lines), region.command


def copy_output():
    cfg = load_config()
    pane_id = focused_pane_id()
    if not pane_id:
        toast("copy-output: no focused pane")
        return
    try:
        rows = read_rows(True, 2000)
    except Exception as e:
        log(f"copy_output read: {e}")
        toast(f"copy-output: {e}")
        return
    text, cmd = extract_last_output(rows, cfg)
    if not text:
        toast("copy-output: last command produced no output")
        return
    copy_text(text)
    n_lines = text.count("\n") + 1
    label = f" · {cmd[:36]}" if cmd else ""
    toast(f"Copied {n_lines} line{'s' * (n_lines != 1)}{label}")


# ---------------------------------------------------------------------------
# fzf scrollback grabber popup (prefix+shift+f): fuzzy-find paths/tokens/lines


def collect_grab_items(rows, cfg, local_cwd=None, title=None):
    """Collect deduplicated (kind, copy_value, raw_value) tuples from unwrapped
    scrollback, most recent first, tracking PWD across prompts."""
    inputs = _find_prompt_inputs(rows, cfg)
    scroll_meta = track_scrollback(rows, cfg)
    items = []
    seen = set()

    def add(kind, copy_val, raw_val=None):
        raw_val = copy_val if raw_val is None else raw_val
        key = (kind, copy_val)
        if copy_val and key not in seen:
            seen.add(key)
            items.append((kind, copy_val, raw_val))

    # Build per-block regions so each command's output gets its own prompt PWD!
    blocks = []
    if inputs:
        # Walk forward tracking dir/home across blocks, then iterate newest-first
        cur_dir = None
        remote_home = scroll_meta.get("remote_home")
        prev_host = None
        content_end = len(rows)
        for idx, inp in enumerate(inputs):
            s_row, e_row, m, joined = inp
            cmd = command_after(joined, m)
            p_dir = prompt_dir(rows, s_row, cfg, joined=joined)
            p_user, p_host = prompt_user_host(rows, s_row, cfg, joined=joined)
            if p_host and prev_host and p_host != prev_host:
                cur_dir = None
                remote_home = None
            if p_host:
                prev_host = p_host
            if p_user == "root":
                remote_home = "/root"
            if p_dir and p_dir.startswith("/"):
                cur_dir = posixpath.normpath(p_dir)
            elif p_dir and (p_dir == "~" or p_dir.startswith("~/")):
                cur_dir = expand_home(p_dir, remote_home)
            elif p_dir and cur_dir and not _dir_matches_shown(cur_dir, p_dir):
                cur_dir = None

            next_start = prompt_start(rows, inputs[idx + 1][0], cfg, joined=inputs[idx + 1][3]) if idx + 1 < len(inputs) else content_end
            reg = Region(e_row + 1, next_start, cmd, p_dir, p_user, p_host)
            block_meta = {"tracked_dir": cur_dir, "remote_home": remote_home}
            blocks.append((reg, block_meta))

            out_lines = [rows[r].strip() for r in range(e_row + 1, next_start) if rows[r].strip()]
            first_word = _strip_wrappers(cmd.split())[0] if cmd.split() else ""
            if first_word == "pwd" and len(out_lines) == 1 and out_lines[0].startswith("/"):
                cur_dir = posixpath.normpath(out_lines[0])
                if p_dir == "~":
                    remote_home = cur_dir
                elif p_dir and p_dir.startswith("~/") and cur_dir.endswith(p_dir[1:]):
                    remote_home = cur_dir[:-len(p_dir[1:])] or "/"
            else:
                cd_target = _parse_cd_target(cmd)
                if cd_target and not any(CD_ERROR_RE.search(line) for line in out_lines):
                    nd = _apply_cd(cur_dir, cd_target, remote_home)
                    if nd:
                        cur_dir = nd
    else:
        blocks.append((Region(0, len(rows)), scroll_meta))

    # Newest block first, newest line first within each block
    for reg, bmeta in reversed(blocks):
        if reg.start >= reg.end:
            continue
        for hit in reversed(find_paths(rows, reg, cfg, local_cwd=local_cwd, title=title, scroll_meta=bmeta)):
            add("path", hit.copy, hit.raw)
        for hit in reversed(find_net(rows, reg)):
            add("net", hit.copy)
        for hit in reversed(find_ids(rows, reg)):
            add("id", hit.copy)
        for hit in reversed(find_lines(rows, reg)):
            add("line", hit.copy)
    return items


def grab_scrollback():
    cfg = load_config()
    pane_id = focused_pane_id()
    if not pane_id:
        print("grab: no focused pane", file=sys.stderr)
        return 1
    cwd, title = pane_info()
    local_cwd = cwd if not is_remote(pane_id, cfg) else None
    rows = read_rows(True, 1500)
    items = collect_grab_items(rows, cfg, local_cwd=local_cwd, title=title)
    if not items:
        toast("grab: nothing in scrollback")
        return 0

    colors = {"path": "\x1b[33m", "net": "\x1b[36m", "id": "\x1b[35m", "line": "\x1b[90m"}
    # Format: "<colored tag>\t<copy_val>\t<raw_val>"
    fzf_lines = []
    for kind, copy_val, raw_val in items:
        c = colors.get(kind, "")
        display = copy_val.replace("\t", " ")
        fzf_lines.append(f"{c}[{kind:4s}]\x1b[0m\t{display}\t{raw_val.replace(chr(9), ' ')}")

    fzf_bin = next(
        (p for p in ("fzf", "/opt/homebrew/bin/fzf", "/usr/local/bin/fzf")
         if (os.path.isabs(p) and os.access(p, os.X_OK)) or (not os.path.isabs(p) and any(
             os.access(os.path.join(d, p), os.X_OK) for d in os.environ.get("PATH", "").split(os.pathsep) if d
         ))),
        "fzf",
    )
    proc = subprocess.run(
        [
            fzf_bin, "--ansi", "--multi", "--no-sort", "--reverse",
            "--delimiter=\t", "--with-nth=1,2",
            "--prompt=grab> ",
            "--header=enter: copy | ctrl-o: paste to pane | ctrl-y: copy raw | tab: multi | ^n/^p move", "--bind=ctrl-n:down,ctrl-p:up",
            "--expect=ctrl-o,ctrl-y",
        ],
        input=("\n".join(fzf_lines) + "\n").encode(),
        stdout=subprocess.PIPE,
    )
    if proc.returncode != 0:
        return 0
    out_lines = proc.stdout.decode(errors="ignore").splitlines()
    if not out_lines:
        return 0
    key = out_lines[0]
    picked_lines = out_lines[1:]
    if not picked_lines:
        return 0
    col = 2 if key == "ctrl-y" else 1
    chosen = "\n".join(line.split("\t")[col] for line in picked_lines if "\t" in line)
    if not chosen:
        return 0
    copy_text(chosen)
    if key == "ctrl-o":
        send_text(chosen)
        shown = chosen.splitlines()[0][:64]
        toast(f"Pasted: {shown}")
    else:
        n = len(picked_lines)
        shown = chosen.splitlines()[0][:64] if n == 1 else f"{n} items"
        toast(f"Copied: {shown}")
    return 0


def main():
    global TARGET
    try:
        arg = sys.argv[1:]
        if len(arg) == 3:
            TARGET = (arg[1], arg[2])
        if arg[:1] == ["copy-output"]:
            copy_output()
        elif arg[:1] == ["grab"]:
            return grab_scrollback()
        elif arg[:1] == ["toast"]:
            t = " ".join(arg[1:]).replace("\n", " ")
            toast("Copied: " + (t if len(t) <= 72 else "…" + t[-71:]))
        elif arg[:1] == ["overlay"]:
            overlay()
        else:
            print(__doc__.split("\n\n")[0], file=sys.stderr)
            return 2
    except Exception as e:
        log(f"error: {e!r}")
        print(f"copy-path: {e}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
