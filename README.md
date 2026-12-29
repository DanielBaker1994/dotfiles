# dotfiles

```bash
./setup.sh          # menu: every item ✔/✘, pick (enter = every ✘), see the commands, confirm. Any new or broken Mac.
./setup.sh -y       # same, every question answered yes
./setup.sh check    # read-only report
./setup.sh plan     # every command install would run, nothing changed
```

## One app

```bash
./setup.sh apps lens        # or bansho | twigly | dbVoiceAnywhere | dbDB (several: apps lens twigly; none: all five)
./setup.sh plan apps lens   # what that would run, nothing changed
```

The browser downloads the release zip into `~/Downloads` (sign in to GitHub for private repos); old copies there are
listed and you're asked before they're deleted. The install replaces `/Applications/<App>.app`; your settings in
`~/external` are never deleted or overwritten.

This Mac's choices (worktrees on prefix+n, default session name, sudo cache) live in `~/external/dotfiles.toml`, made from
`dotfiles.example.toml`. Repos live at `~/src/<repo>` (dotfiles is the exception). Rules shared with bansho, twigly, dbVoiceAnywhere, lens and dbDB:
[`CONVENTIONS.md`](CONVENTIONS.md).

## The rule

**`setup.sh` is the only setup script.** No `install.sh`, `bootstrap.sh`, `*-update.sh`, Makefile,
Brewfile or brew list next to it. `./setup.sh check` fails if one shows up.

- **New tool** a config or script needs: add one line to `DEPS` at the top of `setup.sh`
  (`command|brew formula|what needs it`). `check` then reports it, `./setup.sh` offers to install it.
- **New install/build step**: add a subcommand to `setup.sh`, check it in `check`, and ask about it
  in the interactive run. Every command that changes the machine goes through `run` (prints it; on
  failure prints it again to retry by hand).
- **App-specific install steps** belong in the app (`Contents/Resources/setup.sh install`), not here.

## Rex prefix+n (new session)

A popup (`rex/pick.sh --newprompt`) with fzf as a readline line editor: `^w` word, `^u`/`^k` to start/end, `^a`/`^e`, `⌥b`/`⌥f`, `^n`/`^p`.
A typed name offers places to make it (`~/jira/NAME`, `~/tmp/<date>-NAME`, never saved); existing folders are completed only when you type a path.
Other suggestions: Jira tickets from Bansho's polled data (any `*jira*`/`*ticket*`/`*issue*` json under `~/.config/bansho`; skipped when absent),
and live path completion (also zoxide/sesh folders) (prefix + substring, symlinks, relative paths). `tab` / `^y` completes, `⏎` takes the highlighted suggestion when the input matches it
(else the typed text — plain names go under `~/jira/`, file paths open or create that directory directly), `⌥⏎` always uses the typed text, empty `⏎` = `~/jira/YYYY_MM_DD_{a-z}` (second row: the same under `~/tmp`; pattern: `new-session-default` in `~/external/dotfiles.toml`).
The popup footer shows the config sources (`~/external/dotfiles.toml`, `~/external/twigly.toml`, `~/.dotfiles/rex/pick.sh`, `rex/init.lua`).
Then worktrees y/n (`^t` flips) and the repos, in the same popup. Test without Rex: `rex/test_newsession.sh`. Sample: `rex/new-session-popup.txt`.

## Rex prefix+w / prefix+a / prefix+n photo

Frosted glass: today's Japan photo (`ghostty/images/current.jpg`, rotated daily) blurred, filling the popup, drawn by `rex/popup-bg.sh`.
Colours and layout: `rex/popup.fzfrc`. Baked once per photo into `~/Library/Caches/dotfiles/popup-bg/` (safe to delete).

## Subcommands

```bash
./setup.sh deps              # brew install every missing dependency
./setup.sh install           # everything, no questions
./setup.sh fix               # symlinks + ~/external placeholders
./setup.sh node              # mdgen node helpers (npm output on screen)
./setup.sh apps [NAME|ZIP]   # one app or all four (see "One app" above; each app's own setup.sh does its steps)
./setup.sh remote HOST       # vim clipboard on an ssh box
./setup.sh sudo-cache        # one sudo password lasts 60 min in every terminal
./setup.sh configs [NAME]    # where every config and log lives (configs.toml); prefix+w → DanielConfigs shows them
./setup.sh logs [NAME]       # every log file; NAME (dotfiles, bansho, twigly, dbVoiceAnywhere, lens, dbDB): its last 40 lines
./setup.sh test              # markdown regression check
```

