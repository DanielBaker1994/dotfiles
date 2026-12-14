#!/usr/bin/env python3
"""rexssh: a Rex session per host from ~/external/rex/ssh-hosts.toml: ssh in, wait for the prompt, type its lines.

  rexssh UAT1R                 Rex session UAT1R running `ssh <ssh>`; after login types each `send` line, then shows it
  rexssh UAT1R --no-show       same, without switching the Rex window (tests, scripts)
  rexssh UAT1R --print         print the ssh command it would run (one line, shell-quoted), connect nothing
  rexssh --list                host names (Rex prefix+w lists them as ssh rows)

Config: ~/external/rex/ssh-hosts.toml (machine-local; this file is only the logic), one table per host:
  [UAT1R]
  ssh     = "-i ~/.ssh/uat_ed25519 appuser@uat1r.example.com"   # everything after `ssh`, shell-quoted
  send    = ['echo "hello world"']                              # typed after login, each after a prompt
  rc      = "~/external/rex/rc/uat.bashrc"                      # optional: this Mac's file as the remote bash's rc
                                                                # (sent inside the ssh command; nothing is written on the server)
  prompt  = '[$#%>❯] ?$'                                        # optional: regex for the logged-in prompt line
  timeout = 30                                                  # optional: seconds to wait for each prompt
UAT* PRD* PROD* DEV* sessions are moved into session REMOTE by rex/group.lua; --reuse (prefix+w) shows an open tab.
A live session with that name gets a new tab. Log: ~/Library/Logs/dotfiles/rexssh.log
"""
import base64
import json
import os
import re
import shlex
import subprocess
import sys
import time
import tomllib
from typing import Any

CONFIG = os.path.expanduser(os.environ.get("REXSSH_CONFIG", "~/external/rex/ssh-hosts.toml"))
LOG = os.path.expanduser("~/Library/Logs/dotfiles/rexssh.log")
REX_APP_CLI = os.path.expanduser("~/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex")
DEFAULT_PROMPT = r"[$#%>❯] ?$"


class Fail(Exception):
    pass


def log(msg):
    os.makedirs(os.path.dirname(LOG), exist_ok=True)
    with open(LOG, "a") as f:
        f.write(f"{time.strftime('%FT%T')} {msg}\n")


def rex(*args, check=True) -> Any:
    exe = next((p for p in [*(os.path.join(d, "rex") for d in os.environ.get("PATH", "").split(os.pathsep) if d), REX_APP_CLI]
                if os.access(p, os.X_OK)), "rex")
    r = subprocess.run([exe, *args], capture_output=True, text=True)
    if r.returncode and check:
        raise Fail(f"rex {' '.join(args[:2])}: {(r.stderr or r.stdout).strip()}")
    try:
        return json.loads(r.stdout)
    except ValueError:
        return r.stdout


def hosts():
    try:
        with open(CONFIG, "rb") as f:
            return tomllib.load(f)
    except FileNotFoundError:
        return {}


def host(name):
    table = hosts().get(name)
    if not isinstance(table, dict) or not str(table.get("ssh", "")).strip():
        raise Fail(f"{name}: no [{name}] with an ssh = line in {CONFIG}")
    send = table.get("send", [])
    argv = ["ssh", *(os.path.expanduser(w) for w in shlex.split(table["ssh"]))]
    if table.get("rc"):
        argv[1:1] = ["-t"]   # a tty for the interactive bash the remote command starts
        argv.append(remote_rc_command(os.path.expanduser(table["rc"])))
    return {
        "argv": argv,
        "send": [send] if isinstance(send, str) else list(send),
        "prompt": re.compile(table.get("prompt") or DEFAULT_PROMPT),
        "timeout": float(table.get("timeout", 30)),
    }


def remote_rc_command(path):
    """The remote command that starts bash with the local file PATH as its rc: base64 inside the command, decoded by
    the server's bash, so quoting never matters and nothing is written there. The outer bash -c works whatever the
    login shell is (process substitution needs bash)."""
    try:
        with open(path, "rb") as f:
            b64 = base64.b64encode(f.read()).decode()
    except OSError as e:
        raise Fail(f"rc file {path}: {e.strerror}")
    return f"exec bash -c 'exec bash --rcfile <(echo {b64} | base64 -d) -i'"


def screen(s, b):
    text = rex("capture", "-s", s, "-b", b, "--trim", check=False)
    return [l.rstrip() for l in text.split("\n")] if isinstance(text, str) else []


def where(b, default):
    """The session that holds block b now (rex/group.lua moves UAT*/PRD*/PROD*/DEV* tabs into REMOTE)."""
    for x in rex("ls", "--json")["sessions"]:
        got = rex("window", "ls", "-s", x["session_id"], "--json", check=False)
        if isinstance(got, dict) and b in json.dumps(got):
            return x["session_id"]
    return default


def wait_prompt(s, b, h, after=0):
    """Wait until the last non-empty screen line (past row `after`) is a prompt; returns the row count then."""
    end = time.time() + h["timeout"]
    while time.time() < end:
        s = where(b, s)
        proc = rex("block", "call", "-s", s, "-b", b, "process", check=False)
        if isinstance(proc, dict) and proc.get("last_exit") is not None:
            raise Fail(f"ssh ended (exit {proc['last_exit'].get('code', proc['last_exit'])}): " + " | ".join(l for l in screen(s, b)[-4:] if l))
        rows = [l for l in screen(s, b)]
        while rows and not rows[-1]:
            rows.pop()
        if len(rows) > after and rows and h["prompt"].search(rows[-1]):
            return len(rows)
        time.sleep(0.25)
    raise Fail(f"no prompt matching /{h['prompt'].pattern}/ within {h['timeout']:.0f}s; last line: {(screen(s, b) or [''])[-1]!r}")


def remote_tab(name):
    """(session, window) of the REMOTE tab for host name (rex/group.lua labels it "N NAME"), or None."""
    s = next((x["session_id"] for x in rex("ls", "--json")["sessions"] if x["label"] == "REMOTE"), None)
    for w in rex("window", "ls", "-s", s, "--json")["windows"] if s else []:
        if name in (w["label"] or "").split():
            return s, w
    return None


def open_host(name, show=True, client=None, reuse=False):
    h = host(name)
    tab = remote_tab(name) if reuse else None
    if tab:   # already connected: show it instead of a second ssh
        s, w = tab
        if show:
            rex(*(["-C", client] if client else []), "do", "session.select", f"session_id={s}")
            rex("window", "focus", w["window_id"], "-s", s)
        return s, w["focused_block_id"]
    live = next((x["session_id"] for x in rex("ls", "--json")["sessions"] if x["label"] == name), None)
    if live:
        made = rex("window", "new", name, "-s", live, "--keep-open", "--focus=false", "--json", "--", *h["argv"])
        s, b = live, made["block_ids"][0]
    else:
        made = rex("new", name, "--window", name, "--keep-open", "--json", "--", *h["argv"])
        s, b = made["session_id"], made["initial_windows"][0]["block_ids"][0]
    log(f"{name}: {' '.join(h['argv'])} -> {s} {b}")
    if show:
        rex(*(["-C", client] if client else []), "do", "session.select", f"session_id={s}")
    rows = wait_prompt(s, b, h)
    log(f"{name}: logged in")
    for line in h["send"]:
        s = where(b, s)
        rex("send", "-s", s, "-b", b, line)
        rex("send-key", "-s", s, "-b", b, "enter")
        time.sleep(0.3)
        rows = wait_prompt(s, b, h, after=rows)
        log(f"{name}: sent {line!r}")
    return s, b


def main(argv):
    if not argv or argv[0] in ("-h", "--help"):
        print((__doc__ or "").strip())
        return 0 if argv else 2
    if argv[0] == "--list":
        for name in hosts():
            print(name)
        return 0
    name, show, client = argv[0], "--no-show" not in argv, None
    if "--print" in argv:
        try:
            print(shlex.join(host(name)["argv"]))
        except Fail as e:
            print(f"rexssh {name}: {e}", file=sys.stderr)
            return 1
        return 0
    if "--client" in argv:
        client = argv[argv.index("--client") + 1]
    try:
        s, b = open_host(name, show, client, "--reuse" in argv)
    except Fail as e:
        log(f"ERROR {name}: {e}")
        print(f"rexssh {name}: {e}", file=sys.stderr)
        return 1
    print(f"{name}: logged in, {len(host(name)['send'])} line(s) sent  (session {s}, block {b})")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
