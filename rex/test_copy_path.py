#!/usr/bin/env python3
"""Tests for copy-path's text rules: python3 test_copy_path.py"""

import importlib.util
import io
import os
import pty
import tempfile
import threading
import time
import unittest
from unittest import mock

HERE = os.path.dirname(os.path.realpath(__file__))
spec = importlib.util.spec_from_file_location("copy_path", os.path.join(HERE, "copy-path.py"))
assert spec and spec.loader
cp = importlib.util.module_from_spec(spec)
spec.loader.exec_module(cp)

CFG = cp.load_config(os.path.join(HERE, "copy-path.toml"))

# real starship screen: an ssh session (remote prompt), then back home
HOME_SERVER = """\
root in 🌐 mediaserver in ~
(INS) ❯ ls
docker-dashboard
root in 🌐 mediaserver in ~
(INS) ❯ pwd
/root
root in 🌐 mediaserver in ~
(INS) ❌ 130 ❯ Read from remote host 10.0.0.84: Connection reset by peer
Connection to 10.0.0.84 closed.
client_loop: send disconnect: Broken pipe
WARNING: ssh is not Homebrew: /opt/homebrew/bin/ssh
~/home_server via 🐍 v3.14.7 took 6h3m38s
(INS) ❯ ls
a                       plex_movies.pdf         Report.py
automation_scripts.sh   plex_tv.pdf             server.csr
docker_commands.sh      PlexAmpPopularLibrar.py server.key
Dockerfile              plexenv                 sync.py
~/home_server via 🐍 v3.14.7
(INS) ❯ """.split("\n")


def cfg(**over):
    c = dict(CFG)
    c.update(over)
    return c


def screen(rows):
    """Rows as pane.read returns them: trailing spaces (after an empty prompt) dropped."""
    return [r.rstrip() for r in rows]


def run(rows, conf=CFG, **kw):
    rows = screen(rows)
    region = cp.find_region(rows, conf)
    return region, cp.find_paths(rows, region, conf, **kw)


def copies(hits):
    return [h.copy for h in hits]


class RegionTest(unittest.TestCase):
    def test_last_output_only(self):
        region, hits = run(HOME_SERVER)
        self.assertEqual((region.start, region.end), (13, 17))
        self.assertEqual(region.command, "ls")
        self.assertEqual(region.dir, "~/home_server")
        self.assertNotIn("/root", copies(hits))
        self.assertNotIn("/opt/homebrew/bin/ssh", copies(hits))

    def test_ssh_prompt_dir(self):
        rows = HOME_SERVER[:6]   # ends at the remote "pwd" prompt
        region, hits = run(rows + ["root in 🌐 mediaserver in ~", "(INS) ❯ "])
        self.assertEqual(region.command, "pwd")
        self.assertEqual(region.dir, "~")
        self.assertEqual(copies(hits), ["/root"])

    def test_no_prompt_is_whole_screen(self):
        rows = ["  see src/app.py for details", "", "  ~/notes/todo.md"]
        region, hits = run(rows)
        self.assertEqual((region.start, region.end), (0, 3))
        self.assertEqual(copies(hits), ["src/app.py", "~/notes/todo.md"])

    def test_agent_pane_is_whole_screen(self):
        region = cp.find_region(HOME_SERVER, CFG, whole_screen=True)
        self.assertEqual(region.start, 0)

    def test_running_command_after_prompt(self):
        rows = ["~/proj", "(INS) ❯ tail -f log/app.log", "wrote build/out.js", ""]
        region, hits = run(rows)
        self.assertEqual((region.start, region.end), (2, 3))
        self.assertEqual(copies(hits), ["~/proj/build/out.js"])

    def test_previous_prompt_scrolled_away(self):
        rows = ["x/y.txt", "~/proj", "(INS) ❯ "]
        region, hits = run(rows)
        self.assertEqual((region.start, region.end), (0, 1))
        self.assertEqual(copies(hits), ["~/proj/x/y.txt"])


class LsTest(unittest.TestCase):
    def test_bare_names_and_dirs(self):
        _, hits = run(HOME_SERVER)
        got = copies(hits)
        for name in ("a", "plexenv", "Dockerfile", "Report.py", "server.key"):
            self.assertIn(f"~/home_server/{name}", got)
        self.assertEqual(len(got), 12)

    def test_plain_bash_remote_prompt(self):
        rows = ["root@box:/var/log# ls", "syslog  nginx  auth.log", "root@box:/var/log# "]
        region, hits = run(rows, cfg(prompt_height=2))
        self.assertEqual(region.dir, "/var/log")
        self.assertEqual(copies(hits), ["/var/log/syslog", "/var/log/nginx", "/var/log/auth.log"])

    def test_long_listing_takes_name_column(self):
        rows = ["~/proj", "(INS) ❯ ls -la",
                "total 48",
                "drwxr-xr-x@  4 dan  staff   128 Sep 27 12:17 herdr",
                "-rw-r--r--@  1 dan  staff  2204 Sep 27 12:44 config.toml",
                "lrwxr-xr-x@  1 dan  staff    46 Sep 26 15:16 cfg -> /etc/herdr/config.toml",
                "~/proj", "(INS) ❯ "]
        _, hits = run(rows)
        self.assertEqual(copies(hits), ["~/proj/herdr", "~/proj/config.toml", "~/proj/cfg",
                                        "/etc/herdr/config.toml"])

    def test_ls_of_other_dir(self):
        rows = ["~/proj/sub", "(INS) ❯ ls ../lib", "util.py  helpers", "~/proj/sub", "(INS) ❯ "]
        _, hits = run(rows)
        self.assertEqual(copies(hits), ["~/proj/lib/util.py", "~/proj/lib/helpers"])

    def test_ls_headers(self):
        rows = ["~/p", "(INS) ❯ ls a b", "a:", "x.txt", "", "b:", "y", "~/p", "(INS) ❯ "]
        _, hits = run(rows)
        self.assertEqual(copies(hits), ["~/p/a", "~/p/a/x.txt", "~/p/b", "~/p/b/y"])

    def test_ls_F_markers(self):
        rows = ["~/p", "(INS) ❯ ls -F", "bin/  run.sh*  link@", "~/p", "(INS) ❯ "]
        _, hits = run(rows)
        self.assertEqual(copies(hits), ["~/p/bin/", "~/p/run.sh", "~/p/link"])


    def test_right_prompt_clock_is_not_an_ls_arg(self):
        rows = ["~/p", "❯ ls" + " " * 60 + "10:58", "README.md  src", "~/p", "❯" + " " * 70 + "10:59"]
        region, hits = run(rows)
        self.assertEqual(region.command, "ls")
        self.assertEqual(copies(hits), ["~/p/README.md", "~/p/src"])

    def test_right_prompt_segments_before_clock(self):
        rows = ["~/p", "❯ ls d   took 3s ✘ 1 10:58", "a.txt", "~/p", "❯ "]
        region, hits = run(rows)
        self.assertEqual(region.command, "ls d")
        self.assertEqual(copies(hits), ["~/p/d/a.txt"])


class TokenTest(unittest.TestCase):
    def out(self, command, *lines, **over):
        rows = ["~/p", f"(INS) ❯ {command}", *lines, "~/p", "(INS) ❯ "]
        return copies(run(rows, cfg(**over))[1])

    def test_grep_line_numbers(self):
        self.assertEqual(self.out("rg foo", "src/a.py:12:3: foo()", "b/c.rs:7:foo"),
                         ["~/p/src/a.py", "~/p/b/c.rs"])

    def test_git_status(self):
        self.assertEqual(self.out("git status", "\tmodified:   x/y.py", "\tnew file:   README.md"),
                         ["~/p/x/y.py", "~/p/README.md"])

    def test_rejects_non_paths(self):
        got = self.out("echo", "see https://herdr.dev/x --flag v3.14.7 3.14 2024/01/02",
                       "commit 2927dcf2bc95fe53a7143c040bbdcbcf804d65ed done words here")
        self.assertEqual(got, [])

    def test_bare_words_need_ls(self):
        self.assertEqual(self.out("cat notes", "plexenv Dockerfile"), [])

    def test_quotes_and_punctuation(self):
        self.assertEqual(self.out("make", "error in 'lib/x.c', see (docs/y.md)."),
                         ["~/p/lib/x.c", "~/p/docs/y.md"])

    def test_key_value(self):
        self.assertEqual(self.out("env", "CONFIG=~/.config/app.toml"), ["~/.config/app.toml"])

    def test_dotfiles_only_in_listings(self):
        self.assertEqual(self.out("jq .a", "use .workspace_id or .bashrc"), [])
        self.assertEqual(self.out("ls -a", ".bashrc  .config"), ["~/p/.bashrc", "~/p/.config"])

    def test_single_letter_slashes_are_prose(self):
        self.assertEqual(self.out("rm -i x", "remove? y/N", "or a/bc"), ["~/p/a/bc"])

    def test_without_ps1(self):
        self.assertEqual(self.out("find .", "./a/b.txt", "../c.md", use_ps1=False),
                         ["./a/b.txt", "../c.md"])

    def test_wrapped_path(self):
        rows = ["~/p", "(INS) ❯ echo", "x /very/long/pa", "th/file.txt y", "~/p", "(INS) ❯ "]
        region = cp.find_region(rows, CFG)
        hits = cp.find_paths(rows, region, CFG, wrap_width=15)
        self.assertEqual(copies(hits), ["/very/long/path/file.txt"])
        self.assertEqual(hits[0].spans, [(2, 2, 15), (3, 0, 11)])


class ResolveTest(unittest.TestCase):
    def test_resolve(self):
        c = cfg(use_ps1=True)
        self.assertEqual(cp.resolve("./a", "~/p", None, c), "~/p/a")
        self.assertEqual(cp.resolve("../a", "~/p/q", None, c), "~/p/a")
        self.assertEqual(cp.resolve("a/", "/srv", None, c), "/srv/a/")
        self.assertEqual(cp.resolve("/etc/x", "~/p", None, c), "/etc/x")
        self.assertEqual(cp.resolve("~/x", "/srv", None, c), "~/x")
        self.assertEqual(cp.resolve("~/x", "/srv", "/home/me", c), "/home/me/x")
        self.assertEqual(cp.resolve("~", "/srv", "/home/me", c), "/home/me")
        self.assertEqual(cp.resolve("~bob/x", "/srv", "/home/me", c), "~bob/x")
        self.assertEqual(cp.resolve("a", None, None, c), "a")
        self.assertEqual(cp.resolve("./a", "~/p", "/home/me", cfg(use_ps1=False)), "./a")

    def test_check_exists_is_local_only(self):
        rows = ["$ out", "README.md plexenv"]   # no dir in any prompt
        region = cp.Region(1, 2, "cat", None)
        c = cfg(check_exists=True)
        here = cp.find_paths(rows, region, c, local_cwd=HERE)
        self.assertEqual(copies(here), [os.path.join(HERE, "README.md")])
        # over ssh (no local cwd) a bare word never touches the local disk
        self.assertEqual(copies(cp.find_paths(rows, region, c)), ["README.md"])


class LocalTest(unittest.TestCase):
    """A local pane: every copy is a full path from $HOME / the shell's cwd."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.home = os.path.realpath(self.tmp.name)
        self.proj = os.path.join(self.home, "code", "proj")
        os.makedirs(os.path.join(self.proj, "src"))
        self.env = mock.patch.dict(os.environ, {"HOME": self.home})
        self.env.start()

    def tearDown(self):
        self.env.stop()
        self.tmp.cleanup()

    def check(self, prompt, expect, out="./test.txt test.txt ../up.md /etc/hosts ~/notes.md",
              cmd="echo", cwd=None):
        lines = prompt.split("\n")
        rows = screen(lines[:-1] + [lines[-1] + cmd, out] + lines[:-1] + [lines[-1]])
        region = cp.find_region(rows, CFG)
        self.assertEqual((region.start, region.end), (len(lines), len(lines) + 1), "prompt not recognised")
        got = copies(cp.find_paths(rows, region, CFG, local_cwd=cwd or self.proj))
        self.assertEqual(got, expect)
        for path in got:
            self.assertTrue(path.startswith("/"), path)

    def full(self, rel):
        return os.path.normpath(os.path.join(self.proj, rel))

    def test_relative_names_join_the_prompt_dir(self):
        expect = [self.full("test.txt"), self.full("test.txt"), self.full("../up.md"),
                  "/etc/hosts", os.path.join(self.home, "notes.md")]
        for prompt in [
            "~/code/proj via 🐍\n(INS) ❯ ",        # starship (the real one here)
            "~/code/proj\n❯ ",                      # pure
            "~/code/proj ❯ ",
            "bob@mac:~/code/proj$ ",                 # bash
            f"bob@mac:{self.proj}$ ",
            "bob@mac ~/code/proj % ",                # zsh with %~
            "bob@mac proj % ",                       # macOS zsh default (%1~): name only
            "[bob@mac proj]$ ",                      # fedora: name only
            "mac:proj bob$ ",                        # macOS bash default: name only
            "➜  proj git:(main) ✗ ",                 # oh-my-zsh robbyrussell
            "bob@mac ~/c/proj> ",                    # fish: abbreviated parents
            "proj on  main via 🐍 v3.14\n❯ ",        # starship truncated to the repo
            "┌──(bob㉿kali)-[~/code/proj]\n└─$ ",     # kali
            "┌─[bob@parrot]─[~/code/proj]\n└──╼ $",   # parrot
            "bob@PC MINGW64 ~/code/proj (main)\n$ ",  # git bash
            "bash-5.2$ ",                            # no dir at all: the shell's cwd
        ]:
            # bash vi-mode (show-mode-in-prompt) puts "(INS) " on the input row
            lines = prompt.split("\n")
            vi = "\n".join(lines[:-1] + ["(INS) " + lines[-1]])
            vi_venv = "\n".join(lines[:-1] + ["(INS) (venv) " + lines[-1]])
            for p in (prompt, vi, vi_venv):
                with self.subTest(prompt=p):
                    self.check(p, expect)

    def test_partial_dir_after_cd(self):
        """The prompt only showed the tail of its dir and the shell has cd'd since."""
        src = os.path.join(self.proj, "src")
        for prompt, cwd in [
            ("code/proj\n(INS) ❯ ", os.path.dirname(self.proj)),  # starship truncated, then cd ..
            ("code/proj\n(INS) ❯ ", src),                          # … then cd src
            ("…/code/proj on  main\n❯ ", src),
            ("bob@mac ~/c/proj> ", src),                           # fish abbreviation, then cd src
            ("[bob@mac proj]$ ", src),
        ]:
            with self.subTest(prompt=prompt, cwd=cwd):
                self.check(prompt, [self.full("test.txt")], out="test.txt", cwd=cwd)

    def test_ls_in_home(self):
        self.check("~ ❯ ", [os.path.join(self.home, "a.txt")], out="a.txt", cmd="ls",
                   cwd=self.home)

    def test_ls_of_subdir(self):
        self.check("bob@mac proj % ", [self.full("src/x.py")], out="x.py", cmd="ls src")

    def test_name_only_prompt_that_isnt_the_cwd_stays_relative(self):
        # the shell has since cd'd elsewhere: "other" can't be placed, don't invent a path
        rows = ["[bob@mac other]$ cat x", "test.txt", "[bob@mac proj]$ "]
        region = cp.find_region(rows, CFG)
        self.assertEqual(copies(cp.find_paths(rows, region, CFG, local_cwd=self.proj)), ["test.txt"])

    def test_prompt_row_above_is_output_not_header(self):
        rows = ["bash-5.2$ cat f", "/var/log/x.log", "bash-5.2$ "]
        region = cp.find_region(rows, CFG)
        self.assertEqual((region.start, region.end), (1, 2))
        self.assertEqual(copies(cp.find_paths(rows, region, CFG, local_cwd=self.proj)),
                         ["/var/log/x.log"])


class RemoteTest(unittest.TestCase):
    """Over ssh only the prompt's text counts (herdr is never on the remote)."""

    def run_remote(self, prompt, out):
        lines = prompt.split("\n")
        rows = screen(lines[:-1] + [lines[-1] + "ls", out] + lines[:-1] + [lines[-1]])
        region = cp.find_region(rows, CFG)
        return copies(cp.find_paths(rows, region, CFG))   # no local_cwd: remote

    def test_absolute_prompt_dir(self):
        self.assertEqual(self.run_remote("bob@srv:/var/log$ ", "./syslog"), ["/var/log/syslog"])

    def test_root_home(self):
        self.assertEqual(self.run_remote("root@srv:~/app# ", "a.py"), ["/root/app/a.py"])
        self.assertEqual(self.run_remote("root in 🌐 srv in ~\n(INS) ❯ ", "a.py"), ["/root/a.py"])
        self.assertEqual(self.run_remote("┌──(root㉿kali)-[~]\n└─# ", "a.py"), ["/root/a.py"])

    def test_unknown_home_stays_tilde(self):
        # bob's home could be /home/bob, /Users/bob, /var/lib/bob: don't guess
        self.assertEqual(self.run_remote("bob@srv:~/app$ ", "a.py"), ["~/app/a.py"])

    def test_local_cwd_is_never_used(self):
        self.assertEqual(self.run_remote("[bob@srv app]$ ", "a.py"), ["a.py"])
        self.assertEqual(self.run_remote("bash-5.2$ ", "a.py"), ["a.py"])


class PromptEdgeTest(unittest.TestCase):
    def test_bare_dollar_needs_a_header(self):
        # a README with "$ npm i" lines is output, not prompts
        rows = ["~/p", "(INS) ❯ cat README.md", "$ npm i", "see docs/a.md", "~/p", "(INS) ❯ "]
        region, hits = run(rows)
        self.assertEqual((region.start, region.end), (2, 4))
        self.assertEqual(copies(hits), ["~/p/docs/a.md"])

    def test_command_args_are_not_the_dir(self):
        rows = ["bob@PC MINGW64 ~/p", "$ ls /etc", "hosts", "bob@PC MINGW64 ~/p", "$ "]
        region, hits = run(rows)
        self.assertEqual(region.dir, "~/p")
        self.assertEqual(region.command, "ls /etc")
        self.assertEqual(copies(hits), ["/etc/hosts"])

    def test_exit_code_prompt(self):
        rows = ["~/p", "(INS) ❌ 130 ❯ ls", "a.txt", "~/p", "(INS) ❯ "]
        region, _ = run(rows)
        self.assertEqual((region.start, region.end, region.dir), (2, 3, "~/p"))


class ConfigTest(unittest.TestCase):
    def test_config_matches_code_defaults(self):
        for key, value in [("prompt_regex", cp.PROMPT_REGEX), ("bare_prompt_regex", cp.BARE_PROMPT_REGEX),
                           ("ps1_dir_regex", cp.DIR_REGEX), ("ps1_header_regex", cp.HEADER_REGEX),
                           ("remote_commands", cp.REMOTE_COMMANDS)]:
            self.assertEqual(CFG[key], value, key)


class OverlayTest(unittest.TestCase):
    def test_pick_copies_and_returns_at_once(self):
        """No flash, no toast: a completed hint returns as soon as it is typed."""
        rows = ["~/p", "(INS) ❯ ls", "a.txt", "~/p", "(INS) ❯ "]
        region, hits = run(rows)
        hits = cp.assign_labels(hits, CFG["alphabet"])
        full = {"x": 0, "y": 0, "width": 80, "height": 5}
        ui = cp.Overlay(rows, region, hits, {"rect": full, "area": full}, CFG)
        master, slave = pty.openpty()
        # typed once the overlay is in raw mode (setraw flushes earlier input)
        threading.Timer(0.02, os.write, (master, b"a")).start()
        picked = []
        with open(slave, "r") as stdin, \
                mock.patch.object(cp.sys, "stdin", stdin), \
                mock.patch.object(cp.sys, "stdout", io.StringIO()), \
                mock.patch.object(cp.os, "get_terminal_size", return_value=os.terminal_size((80, 5))):
            t = time.monotonic()
            got = ui.run(on_pick=picked.append)
            elapsed = time.monotonic() - t
        os.close(master)
        self.assertEqual(got.copy, "~/p/a.txt")
        self.assertEqual(picked, [got])
        self.assertLess(elapsed, 0.1)   # 20ms of that is the simulated typing


class SpeedTest(unittest.TestCase):
    def test_full_screen_is_fast(self):
        rows = (["~/p", "(INS) ❯ ls -la"] +
                [f"-rw-r--r--@  1 dan  staff  2204 Sep 27 12:44 file{i}.txt" for i in range(200)] +
                ["~/p", "(INS) ❯ "])
        t = time.monotonic()
        _, hits = run(rows, local_cwd=None)
        cp.assign_labels(hits, CFG["alphabet"])
        self.assertLess(time.monotonic() - t, 0.05)
        self.assertEqual(len(hits), 200)


class LabelTest(unittest.TestCase):
    def test_prefix_free(self):
        for n in (1, 25, 26, 60, 200):
            labels = cp.hint_labels(n, CFG["alphabet"])
            self.assertEqual(len(set(labels)), n)
            for a in labels:
                self.assertFalse(any(b != a and b.startswith(a) for b in labels))

    def test_nearest_prompt_gets_first_letter_and_dupes_share(self):
        rows = ["~/p", "(INS) ❯ x", "a.txt b.txt", "a.txt", "~/p", "(INS) ❯ "]
        _, hits = run(rows)
        hits = cp.assign_labels(hits, "asd")
        self.assertEqual([h.label for h in hits], ["a", "s", "a"])


class PromptShapesTest(unittest.TestCase):
    """PS1 + listed name → absolute path, for common prompt shapes."""

    def check(self, prompt, expect, cmd="ls", out="a.txt", dir_=None):
        lines = prompt.split("\n")
        rows = screen(lines[:-1] + [lines[-1] + cmd, out] + lines[:-1] + [lines[-1]])
        region = cp.find_region(rows, CFG)
        self.assertEqual(region.dir, dir_)
        self.assertEqual(copies(cp.find_paths(rows, region, CFG)), expect)

    def test_shapes(self):
        for prompt, dir_ in [
            ("~/proj via 🐍\n❯ ", "~/proj"),
            ("~/proj ❯ ", "~/proj"),
            ("(venv) ~/proj ❯ ", "~/proj"),
            ("bob@box:~/proj$ ", "~/proj"),
            ("(venv) bob@box:~/proj$ ", "~/proj"),
            ("bob@box ~/proj % ", "~/proj"),
            ("bob@box ~/proj $ ", "~/proj"),
            ("~/proj % ", "~/proj"),
            ("~/proj $ ", "~/proj"),
        ]:
            with self.subTest(prompt=prompt):
                self.check(prompt, [dir_ + "/a.txt"], dir_=dir_)

    def test_absolute_dir_and_gt(self):
        self.check("root@box:/var/log# ", ["/var/log/a.txt"], dir_="/var/log")
        self.check("/tmp/x> ", ["/tmp/x/a.txt"], dir_="/tmp/x")

    def test_name_only_prompts(self):
        # the dir as shown; turned into a full path only on a local pane
        self.check("[bob@box proj]$ ", ["a.txt"], dir_="proj")
        self.check("box:proj bob$ ", ["a.txt"], dir_="proj")
        self.check("➜  proj git:(main) ✗ ", ["a.txt"], dir_="proj")

    def test_command_text_is_not_the_prompt_dir(self):
        self.check("~/proj ❯ ", ["~/proj/a.txt"], cmd="echo in /etc", dir_="~/proj")


class ProdPromptShapesTest(unittest.TestCase):
    """Common prod/remote single-line, multi-line, prefixed, and wrapped PS1 shapes."""

    def check_remote(self, prompt, expected_dir, cmd="ls", out="app.log  app.log.1  Makefile"):
        lines = prompt.split("\n")
        rows = screen(lines[:-1] + [lines[-1] + cmd, out] + lines[:-1] + [lines[-1]])
        region = cp.find_region(rows, CFG)
        self.assertEqual((region.start, region.end), (len(lines), len(lines) + 1), f"bad region for {prompt!r}")
        self.assertEqual(region.dir, expected_dir, f"bad dir for {prompt!r}")
        hits = cp.find_paths(rows, region, CFG, local_cwd=None)
        if expected_dir and expected_dir.startswith("/"):
            self.assertEqual(copies(hits), [f"{expected_dir}/app.log", f"{expected_dir}/app.log.1", f"{expected_dir}/Makefile"])

    def test_single_line_prod_prompts(self):
        for prompt, expected_dir in [
            ("user@prod-01:/var/log $ ", "/var/log"),
            ("[user@prod-01:/var/log]$ ", "/var/log"),
            ("[user@prod-01 /var/log] $ ", "/var/log"),
            ("user@prod-01 [/var/log]$ ", "/var/log"),
            ("user@prod-01:/var/log> ", "/var/log"),
            ("user@prod-01:/opt/app (main)$ ", "/opt/app"),
            ("[12:34:56] user@prod-01:/var/log$ ", "/var/log"),
            ("12:34:56 user@prod-01:/var/log$ ", "/var/log"),
            ("2026-12-05 12:34:56 user@prod-01:/var/log$ ", "/var/log"),
            ("[prod] user@prod-01:/var/log$ ", "/var/log"),
            ("[0] user@prod-01:/var/log$ ", "/var/log"),
            ("prod-01:/var/log# ", "/var/log"),
            ("prod-01:/var/log> ", "/var/log"),
            ("(prod) [user@prod-01 /var/log]$ ", "/var/log"),
            ("-bash-4.2$ ", None),
        ]:
            with self.subTest(prompt=prompt):
                self.check_remote(prompt, expected_dir)

    def test_multiline_prod_prompts(self):
        for prompt, expected_dir in [
            ("user@prod-01:/var/log\n$ ", "/var/log"),
            ("user@prod-01 /var/log\n$ ", "/var/log"),
            ("[user@prod-01:/var/log]\n$ ", "/var/log"),
            ("prod-01:/var/log\n# ", "/var/log"),
            ("/var/log\n$ ", "/var/log"),
            ("╭─user@prod-01:/var/log\n╰─$ ", "/var/log"),
            ("┌─[user@prod-01] - [/var/log] - [12:34]\n└─[$] ", "/var/log"),
            ("a/b/c/d/e  main\n(INS) ❯ ", "a/b/c/d/e"),
        ]:
            with self.subTest(prompt=prompt):
                self.check_remote(prompt, expected_dir)

    def test_wrapped_long_prompt(self):
        rows = screen([
            "user@prod-east-01:/opt/services/payments/deployments/curr",
            "ent$ ls",
            "app.log  Makefile",
            "user@prod-east-01:/opt/services/payments/deployments/curr",
            "ent$ ",
        ])
        region = cp.find_region(rows, CFG)
        self.assertEqual((region.start, region.end), (2, 3))
        self.assertEqual(region.dir, "/opt/services/payments/deployments/current")
        hits = cp.find_paths(rows, region, CFG, local_cwd=None)
        self.assertEqual(copies(hits), [
            "/opt/services/payments/deployments/current/app.log",
            "/opt/services/payments/deployments/current/Makefile",
        ])


class RemoteFallbackAndCommandsTest(unittest.TestCase):
    def test_title_dir_fallback_for_basename_prompt(self):
        rows = screen(["[ec2-user@prod-01 nginx]$ ls", "access.log  nginx.conf", "[ec2-user@prod-01 nginx]$ "])
        region = cp.find_region(rows, CFG)
        hits = cp.find_paths(rows, region, CFG, local_cwd=None, title="ec2-user@prod-01:/etc/nginx")
        self.assertEqual(copies(hits), ["/etc/nginx/access.log", "/etc/nginx/nginx.conf"])
        # Stale title with different basename is rejected
        stale = cp.find_paths(rows, region, CFG, local_cwd=None, title="ec2-user@prod-01:/var/tmp")
        self.assertEqual(copies(stale), ["access.log", "nginx.conf"])
        # Editor title is ignored
        self.assertIsNone(cp.title_dir("vim /etc/nginx/nginx.conf"))

    def test_scrollback_pwd_cd_tracking_and_home_learning(self):
        scroll = screen([
            "[ec2-user@prod-01 ~]$ pwd",
            "/home/ec2-user",
            "[ec2-user@prod-01 ~]$ cd /opt/services/payments/current",
            "[ec2-user@prod-01 current]$ cd /does-not-exist",
            "-bash: cd: /does-not-exist: No such file or directory",
            "[ec2-user@prod-01 current]$ cd ../shared/nginx",
            "[ec2-user@prod-01 nginx]$ ls",
            "access.log  error.log.1",
            "[ec2-user@prod-01 nginx]$ ",
        ])
        meta = cp.track_scrollback(scroll, CFG)
        self.assertEqual(meta["tracked_dir"], "/opt/services/payments/shared/nginx")
        self.assertEqual(meta["remote_home"], "/home/ec2-user")
        region = cp.find_region(scroll, CFG)
        hits = cp.find_paths(scroll, region, CFG, local_cwd=None, scroll_meta=meta)
        self.assertEqual(copies(hits), [
            "/opt/services/payments/shared/nginx/access.log",
            "/opt/services/payments/shared/nginx/error.log.1",
        ])

    def test_scrollback_resets_on_host_change(self):
        scroll = screen([
            "[dan@box-a ~]$ cd /var/log/nginx",
            "[dan@box-b nginx]$ ls",
            "access.log",
            "[dan@box-b nginx]$ ",
        ])
        meta = cp.track_scrollback(scroll, CFG)
        self.assertIsNone(meta["tracked_dir"])

    def test_remote_home_template(self):
        c = cfg(remote_home_template="/home/{user}")
        rows = screen(["dbaker@prod:~/app$ ls", "run.sh", "dbaker@prod:~/app$ "])
        region = cp.find_region(rows, c)
        hits = cp.find_paths(rows, region, c, local_cwd=None)
        self.assertEqual(copies(hits), ["/home/dbaker/app/run.sh"])

    def test_sudo_and_piped_ls_and_scrolled_off_long_ls(self):
        for cmd in ("sudo ls /var/log", "ls /var/log | grep log", "sudo -u root ls -la /var/log | tail"):
            rows = screen([
                f"user@prod:/home/user$ {cmd}",
                "-rw-r--r-- 1 root root 1024 Dec 5 11:00 app.log",
                "-rw-r--r-- 1 root root 2048 Dec 5 11:00 syslog",
                "user@prod:/home/user$ ",
            ])
            region = cp.find_region(rows, CFG)
            hits = cp.find_paths(rows, region, CFG, local_cwd=None)
            self.assertEqual(copies(hits), ["/var/log/app.log", "/var/log/syslog"], cmd)

        # Prompt scrolled off top of visible screen, only ls -la rows remain
        scrolled = screen([
            "-rw-r--r-- 1 root root 1024 Dec 5 11:00 app.log",
            "-rw-r--r-- 1 root root 2048 Dec 5 11:00 syslog",
            "drwxr-xr-x 2 root root 4096 Dec 5 11:00 nginx",
            "root@prod:/var/log# ",
        ])
        region = cp.find_region(scrolled, CFG)
        hits = cp.find_paths(scrolled, region, CFG, local_cwd=None)
        self.assertEqual(copies(hits), ["/var/log/app.log", "/var/log/syslog", "/var/log/nginx"])

    def test_rotated_logs_outside_ls(self):
        rows = screen([
            "user@prod:/var/log$ grep -l ERROR *",
            "app.log",
            "app.log.1",
            "app.log.2026-12-05",
            "user@prod:/var/log$ ",
        ])
        region = cp.find_region(rows, CFG)
        hits = cp.find_paths(rows, region, CFG, local_cwd=None)
        self.assertEqual(copies(hits), [
            "/var/log/app.log",
            "/var/log/app.log.1",
            "/var/log/app.log.2026-12-05",
        ])


class ModesAndActionsTest(unittest.TestCase):
    def test_find_net_ids_and_lines(self):
        rows = [
            "GET https://api.example.com/v1/orders from 10.0.1.42:8080",
            'req="abc-123" uuid=550e8400-e29b-41d4-a716-446655440000 sha=deadbeef1234',
        ]
        reg = cp.Region(0, 2)
        self.assertEqual(copies(cp.find_net(rows, reg)), ["https://api.example.com/v1/orders", "10.0.1.42:8080"])
        self.assertEqual(copies(cp.find_ids(rows, reg)), [
            "abc-123", "550e8400-e29b-41d4-a716-446655440000", "deadbeef1234"
        ])
        self.assertEqual(copies(cp.find_lines(rows, reg)), rows)

    def test_extract_last_output(self):
        rows = screen([
            "user@prod:/etc$ cat foo.conf",
            "line one",
            "line two",
            "",
            "user@prod:/etc$ ",
        ])
        text, cmd = cp.extract_last_output(rows, CFG)
        self.assertEqual(text, "line one\nline two")
        self.assertEqual(cmd, "cat foo.conf")

    def test_collect_grab_items(self):
        rows = screen([
            "user@prod:/var/log$ ls",
            "app.log",
            "user@prod:/var/log$ echo https://example.com/ok",
            "https://example.com/ok",
            "user@prod:/var/log$ ",
        ])
        items = cp.collect_grab_items(rows, CFG, local_cwd=None)
        kinds_vals = [(k, v) for k, v, _ in items]
        self.assertIn(("net", "https://example.com/ok"), kinds_vals)
        self.assertIn(("path", "/var/log/app.log"), kinds_vals)
        self.assertIn(("line", "app.log"), kinds_vals)

    def test_overlay_shift_paste_and_dot_pwd(self):
        rows = ["user@prod:/var/log$ ls", "app.log", "user@prod:/var/log$ "]
        region, hits = run(rows)
        hits = cp.assign_labels(hits, CFG["alphabet"])
        full = {"x": 0, "y": 0, "width": 80, "height": 4}

        # Shift+A sets paste_picked=True
        ui = cp.Overlay(rows, region, hits, {"rect": full, "area": full}, CFG, base="/var/log")
        master, slave = pty.openpty()
        threading.Timer(0.02, os.write, (master, b"A")).start()
        with open(slave, "r") as stdin, \
                mock.patch.object(cp.sys, "stdin", stdin), \
                mock.patch.object(cp.sys, "stdout", io.StringIO()):
            got = ui.run()
        os.close(master)
        self.assertEqual(got.copy, "/var/log/app.log")
        self.assertTrue(ui.paste_picked)

        # '.' immediately returns the resolved PWD
        ui2 = cp.Overlay(rows, region, hits, {"rect": full, "area": full}, CFG, base="/var/log")
        master, slave = pty.openpty()
        threading.Timer(0.02, os.write, (master, b".")).start()
        with open(slave, "r") as stdin, \
                mock.patch.object(cp.sys, "stdin", stdin), \
                mock.patch.object(cp.sys, "stdout", io.StringIO()):
            got2 = ui2.run()
        os.close(master)
        self.assertEqual(got2.copy, "/var/log")


class MultiSelectTest(unittest.TestCase):
    """Space toggles multi mode: labels mark, Enter/Space/Shift finish; fed as keys, no tty."""
    def ui(self):
        rows = ["user@prod:/var/log$ ls -1", "one.log", "two.log", "three.log", "user@prod:/var/log$ "]
        region, hits = run(rows)
        hits = cp.assign_labels(hits, CFG["alphabet"])
        full = {"x": 0, "y": 0, "width": 80, "height": 6}
        self.assertEqual({h.label: h.copy for h in hits}, {"a": "/var/log/three.log", "s": "/var/log/two.log", "d": "/var/log/one.log"})
        ui = cp.Overlay(rows, region, hits, {"rect": full, "area": full}, CFG, base="/var/log")
        ui.picked = []
        ui.on_pick = ui.picked.append
        return ui

    def test_outside_multi_a_label_picks_and_enter_does_nothing(self):
        ui = self.ui()
        self.assertFalse(ui.feed("\r"))
        self.assertTrue(ui.feed("a"))
        self.assertEqual(ui.result.copy, "/var/log/three.log")

    def test_space_marks_in_order_and_stays_open_then_enter_copies(self):
        ui = self.ui()
        self.assertFalse(ui.feed(" "))
        self.assertFalse(ui.feed("d"))
        self.assertFalse(ui.feed("a"))
        self.assertEqual(ui.marks, ["/var/log/one.log", "/var/log/three.log"])
        ui.update_status()
        self.assertIn("multi", ui.status_text)
        self.assertIn("marked(2)", ui.status_text)
        self.assertIn("space:multi", ui.status_text)
        self.assertTrue(ui.feed("\r"))
        self.assertEqual(ui.result.copy, "/var/log/one.log\n/var/log/three.log")
        self.assertFalse(ui.paste_picked)
        self.assertEqual(ui.picked, [ui.result])

    def test_space_with_marks_finishes_and_without_marks_leaves_multi(self):
        ui = self.ui()
        ui.feed(" ")
        self.assertFalse(ui.feed(" "))
        self.assertFalse(ui.multi)
        self.assertTrue(ui.feed("a"))          # plain pick again
        ui = self.ui()
        ui.feed(" "); ui.feed("s"); ui.feed("a")
        self.assertTrue(ui.feed(" "))
        self.assertEqual(ui.result.copy, "/var/log/two.log\n/var/log/three.log")

    def test_label_again_unmarks_and_enter_without_marks_is_ignored(self):
        ui = self.ui()
        ui.feed(" "); ui.feed("a"); ui.feed("a")
        self.assertEqual(ui.marks, [])
        self.assertFalse(ui.feed("\r"))
        self.assertTrue(ui.multi)

    def test_shift_label_in_multi_marks_it_and_pastes_quoted_on_one_line(self):
        ui = self.ui()
        ui.feed(" ")
        ui.marks = ["/var/my dir/it's.log"]
        self.assertTrue(ui.feed("S"))
        self.assertTrue(ui.paste_picked)
        self.assertEqual(ui.paste_text(), "'/var/my dir/it'\"'\"'s.log' /var/log/two.log")
        self.assertEqual(ui.result.copy, "/var/my dir/it's.log\n/var/log/two.log")

    def test_shift_label_already_marked_does_not_duplicate(self):
        ui = self.ui()
        ui.feed(" "); ui.feed("a")
        self.assertTrue(ui.feed("A"))
        self.assertEqual(ui.picked_texts, ["/var/log/three.log"])

    def test_plain_shift_pick_outside_multi_is_unchanged(self):
        ui = self.ui()
        self.assertTrue(ui.feed("S"))
        self.assertEqual((ui.result.copy, ui.paste_text()), ("/var/log/two.log", "/var/log/two.log"))

    def test_esc_cancels_everything_but_arrows_and_unknown_escapes_are_ignored(self):
        ui = self.ui()
        ui.feed(" "); ui.feed("a")
        for arrow in ("\x1b[A", "\x1b[1;5C", "\x1bOB", "\x1b[3~", "\x1b1", "\x1ba"):
            self.assertFalse(ui.feed(arrow), arrow)
        self.assertEqual(ui.marks, ["/var/log/three.log"])
        self.assertEqual(ui.typed, "")
        self.assertTrue(ui.feed("\x1b"))
        self.assertTrue(ui.cancelled)
        self.assertIsNone(ui.result)
        self.assertEqual(ui.picked, [])

    def test_several_keys_in_one_read(self):
        ui = self.ui()
        self.assertFalse(ui.feed(" a\x1b[Ad"))
        self.assertEqual(ui.marks, ["/var/log/three.log", "/var/log/one.log"])
        self.assertTrue(ui.feed("\r"))

    def test_multi_letter_label_marks_on_completion(self):
        rows = ["user@prod:/var/log$ ls -1"] + [f"f{i:02d}.log" for i in range(30)] + ["user@prod:/var/log$ "]
        region, hits = run(rows)
        hits = cp.assign_labels(hits, CFG["alphabet"])
        full = {"x": 0, "y": 0, "width": 80, "height": 40}
        ui = cp.Overlay(rows, region, hits, {"rect": full, "area": full}, CFG, base="/var/log")
        two = next(h for h in hits if len(h.label) == 2)
        ui.feed(" ")
        self.assertFalse(ui.feed(two.label[0]))
        self.assertEqual(ui.typed, two.label[0])
        self.assertFalse(ui.feed(two.label[1]))     # completes the label: marks, doesn't finish
        self.assertEqual(ui.marks, [two.copy])
        self.assertEqual((ui.typed, ui.multi), ("", True))

    def test_marks_survive_mode_switch_and_tab(self):
        ui = self.ui()
        ui.recompute = lambda mode, whole, use_abs: (ui.region, ui.hits, ui.base)
        ui.feed(" "); ui.feed("a")
        ui.feed("\t"); ui.feed("2"); ui.feed("/")
        self.assertEqual(ui.marks, ["/var/log/three.log"])
        self.assertTrue(ui.multi)

    def test_marked_hit_is_drawn_in_the_mark_style(self):
        ui = self.ui()
        ui.feed(" "); ui.feed("a")
        self.assertIn(ui.s_mark, ui.styled_row(3))
        self.assertNotIn(ui.s_mark, ui.styled_row(1))


class LazyScrollbackTest(unittest.TestCase):
    """overlay_setup reads the scrollback (a rex call) only when it can change the answer."""

    def setup(self, screen, **ctx):
        calls = []
        c = {"session": "s", "pane_id": "b", "frac": [0, 0, 1, 1], "rows": 24, "columns": 80,
             "process_ok": True, "argv0": "zsh", "cwd": "/home/me/p", "title": "", "screen": "\n".join(screen)}
        c.update(ctx)
        with mock.patch.object(cp.os, "get_terminal_size", return_value=os.terminal_size((80, 24))):
            out = cp.overlay_setup(c, CFG, read_scrollback=lambda pane, cfg: calls.append(pane) or [])
        return calls, out

    def test_rows_are_drawn_at_the_float_origin(self):
        """The float is exactly the pane (rex/init.lua passes the pane's rect as bounds): rows go at 0,0, whatever frac says."""
        with mock.patch.object(cp.os, "get_terminal_size", return_value=os.terminal_size((37, 33))):
            ctx = {"frac": [0.5, 0.25, 0.5, 0.75], "columns": 37, "rows": 33, "screen": "~/p\n(INS) ❯ ls\na.txt",
                   "pane_id": "b", "process_ok": True, "argv0": "zsh", "cwd": "/home/me/p"}
            cp.overlay_setup(ctx, CFG, read_scrollback=lambda *a: [])
        self.assertEqual(ctx["rect"], {"x": 0, "y": 0, "width": 37, "height": 33})
        self.assertEqual(ctx["area"], ctx["rect"])

    def test_local_with_command_on_screen_reads_nothing(self):
        calls, (_, _, region, hits, *_rest) = self.setup(["~/p", "(INS) ❯ ls", "a.txt", "~/p", "(INS) ❯ "])
        self.assertEqual(calls, [])
        self.assertEqual(region.command, "ls")
        self.assertEqual(len(hits), 1)

    def test_command_scrolled_off_reads_scrollback_once(self):
        calls, _ = self.setup(["a.txt", "b.txt", "~/p", "(INS) ❯ "])
        self.assertEqual(calls, ["b"])

    def test_remote_with_absolute_prompt_dir_reads_nothing(self):
        calls, (_, _, region, hits, base, *_rest) = self.setup(
            ["user@prod:/var/log$ ls", "app.log", "user@prod:/var/log$ "], argv0="ssh")
        self.assertEqual((calls, base), ([], "/var/log"))

    def test_remote_basename_only_prompt_reads_scrollback(self):
        calls, _ = self.setup(["[user@prod log]$ ls", "app.log", "[user@prod log]$ "], argv0="ssh")
        self.assertEqual(calls, ["b"])

    def test_remote_tilde_prompt_reads_scrollback_for_home(self):
        calls, _ = self.setup(["user@prod:~$ ls", "app.log", "user@prod:~$ "], argv0="ssh")
        self.assertEqual(calls, ["b"])

    def test_unknown_process_counts_as_remote(self):
        calls, _ = self.setup(["[user@prod log]$ ls", "app.log", "[user@prod log]$ "], process_ok=False)
        self.assertEqual(calls, ["b"])

    def test_screen_text_longer_than_the_pane_keeps_the_last_rows(self):
        lines = ["user@prod:/var/log$ ls -1"] + [f"f{i}.log" for i in range(10)] + ["user@prod:/var/log$ "]
        ctx = {"frac": [0, 0, 1, 1], "columns": 80, "rows": 6, "screen": "\n".join(lines), "pane_id": "b", "process_ok": True, "argv0": "ssh"}
        cp_os = mock.patch.object(cp.os, "get_terminal_size", return_value=os.terminal_size((80, 6)))
        with cp_os:
            rows, *_ = cp.overlay_setup(ctx, CFG, read_scrollback=lambda *a: [])
        self.assertEqual(rows, [l.rstrip() for l in lines[-6:]])

    def test_screen_text_lines_are_stripped_like_pane_read(self):
        _, (rows, *_rest) = self.setup(["~/p ", "(INS) ❯ ls  ", "a.txt", "~/p", "(INS) ❯ "])
        self.assertEqual(rows[:2], ["~/p", "(INS) ❯ ls"])


class ChainedCdTest(unittest.TestCase):
    """`cd /var/log; ls -1` typed at a prompt that showed another dir (the ssh case A1)."""
    ROWS = ["admin@h:~$ cd /var/log; ls -1", "apache2", "asl", "wifi.log", "admin@h:/var/log$ "]

    def test_ls_after_cd_lists_bare_names_in_the_dir_the_next_prompt_shows(self):
        region, hits = run(self.ROWS)
        self.assertEqual(region.dir, "/var/log")
        self.assertEqual(copies(hits), ["/var/log/apache2", "/var/log/asl", "/var/log/wifi.log"])

    def test_basename_prompt_takes_the_dir_from_the_cd_target(self):
        rows = ["[admin@h ~]$ cd /var/log; pwd; ls -1", "/var/log", "apache2", "wifi.log", "[admin@h log]$ "]
        region, hits = run(rows)
        self.assertEqual(region.dir, "/var/log")
        self.assertEqual(copies(hits), ["/var/log", "/var/log/apache2", "/var/log/wifi.log"])

    def test_chain_words_skip_cd(self):
        self.assertEqual(cp._first_pipeline_words("cd /x && ls -1 | head"), ["ls", "-1"])
        self.assertEqual(cp._first_pipeline_words("sudo ls /etc"), ["ls", "/etc"])


class PairLabelTest(unittest.TestCase):
    """More than 25 distinct hits: prefix-free two-letter labels; Space-mode marks, backspace, short spans."""
    # 63 hits: two prefix letters, so pairs start with different letters; a/b/c sit far from the prompt (late labels)
    ROWS = ["~/p", "(INS) ❯ ls -1", "a", "b", "c"] + [f"f{i:02d}.txt" for i in range(1, 61)] + ["~/p", "(INS) ❯ "]

    def ui(self):
        rows = self.ROWS
        region, hits = run(rows)
        hits = cp.assign_labels(hits, CFG["alphabet"])
        full = {"x": 0, "y": 0, "width": 80, "height": len(rows)}
        ui = cp.Overlay(rows, region, hits, {"rect": full, "area": full}, CFG, base="/p")
        ui.on_pick = lambda hit: None
        return ui

    def label_of(self, ui, name):
        return next(h.label for h in ui.hits if h.copy.endswith("/" + name))

    def pair(self, ui):
        return next(h for h in ui.hits if len(h.label) == 2)

    def test_there_are_pair_labels(self):
        ui = self.ui()
        self.assertEqual(len({h.copy for h in ui.hits}), 63)
        self.assertTrue(any(len(h.label) == 2 for h in ui.hits))

    def test_pair_label_marks_in_multi_mode(self):
        ui = self.ui()
        h = self.pair(ui)
        ui.feed(" ")
        self.assertFalse(ui.feed(h.label))
        self.assertEqual(ui.marks, [h.copy])
        self.assertFalse(ui.paste_picked)

    def test_backspace_mid_pair_then_other_letter(self):
        ui = self.ui()
        h = self.pair(ui)
        other = next(x for x in ui.hits if len(x.label) == 2 and x.label[0] != h.label[0])
        ui.feed(" ")
        ui.feed(h.label[0])
        ui.feed("\x7f")
        self.assertEqual(ui.typed, "")
        ui.feed(other.label)
        self.assertEqual(ui.marks, [other.copy])

    def test_shift_first_letter_then_backspace_is_plain_again(self):
        ui = self.ui()
        h = self.pair(ui)
        ui.feed(" ")
        ui.feed(h.label[0].upper())
        ui.feed("\x7f")
        self.assertFalse(ui.paste_picked)
        ui.feed(h.label)
        self.assertEqual((ui.marks, ui.result), ([h.copy], None))

    def test_marked_hits_stay_visible_while_the_first_letter_filters(self):
        ui = self.ui()
        marked = self.pair(ui)
        other = next(h for h in ui.hits if len(h.label) == 2 and h.label[0] != marked.label[0])
        ui.feed(" " + marked.label)
        self.assertEqual(ui.marks, [marked.copy])
        ui.feed(other.label[0])
        text = lambda h: __import__("re").sub(r"\x1b\[[0-9;]*m", "", ui.styled_row(h.spans[0][0]))[h.spans[0][1]:][:2]
        self.assertNotIn(marked.copy, {h.copy for h in ui.live()})
        self.assertIn(ui.s_mark + marked.label[0], ui.styled_row(marked.spans[0][0]))   # still the green label
        self.assertEqual(text(marked), marked.label)
        hidden = next(h for h in ui.hits if h.label[0] != other.label[0] and h.copy != marked.copy)
        self.assertNotIn(ui.s_hint + hidden.label[0], ui.styled_row(hidden.spans[0][0]))

    def test_label_again_unmarks_a_pair(self):
        ui = self.ui()
        h = self.pair(ui)
        ui.feed(" " + h.label)
        self.assertEqual(ui.marks, [h.copy])
        ui.feed(h.label)
        self.assertEqual(ui.marks, [])

    def test_pair_marks_then_enter_and_shift_pair_finish(self):
        ui = self.ui()
        a, b = [h for h in ui.hits if len(h.label) == 2][:2]
        ui.feed(" " + a.label)
        self.assertTrue(ui.feed("\r"))
        self.assertEqual(ui.picked_texts, [a.copy])
        ui = self.ui()
        ui.feed(" " + a.label)
        self.assertTrue(ui.feed(b.label.upper()))
        self.assertEqual(ui.picked_texts, [a.copy, b.copy])
        self.assertTrue(ui.paste_picked)

    def test_one_character_name_shows_its_whole_two_letter_label(self):
        ui = self.ui()
        hit = next(h for h in ui.hits if h.copy.endswith("/c"))
        self.assertEqual(len(hit.label), 2)
        r, a, b = hit.spans[0]
        self.assertEqual(b - a, 1)
        plain = __import__("re").sub(r"\x1b\[[0-9;]*m", "", ui.styled_row(r))
        self.assertEqual(plain[a:a + 2], hit.label)
        self.assertEqual(len(plain), len(ui.rows[r]) + max(0, a + 2 - len(ui.rows[r])))

    def test_label_spill_does_not_cover_a_neighbouring_hit(self):
        rows = ["~/p", "(INS) ❯ ls", "a b", "~/p", "(INS) ❯ "]
        region, hits = run(rows)
        hits = cp.assign_labels(hits, CFG["alphabet"])
        for h in hits:
            h.label = "x" + h.label   # force pair labels on one-character spans
        full = {"x": 0, "y": 0, "width": 80, "height": 5}
        ui = cp.Overlay(rows, region, hits, {"rect": full, "area": full}, CFG, base="/p")
        plain = __import__("re").sub(r"\x1b\[[0-9;]*m", "", ui.styled_row(2))
        first, second = sorted(hits, key=lambda h: h.spans[0][1])
        self.assertEqual(plain, first.label + second.label)   # "a b": each label fits its cell + the gap, b stays at col 2

    def test_read_keys_is_a_plain_read_and_a_lone_esc_is_esc(self):
        r, w = os.pipe()
        try:
            t0 = time.monotonic()
            os.write(w, b"\x1b")
            self.assertEqual(cp.read_keys(r), "\x1b")
            self.assertLess(time.monotonic() - t0, 0.02)
            os.write(w, b"\x1b[A")
            self.assertEqual(cp.read_keys(r), "\x1b[A")
        finally:
            os.close(r); os.close(w)


if __name__ == "__main__":
    unittest.main()
