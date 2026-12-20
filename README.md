# dotfiles

```bash
./setup.sh          # menu: every item ✔/✘, pick (enter = every ✘), see the commands, confirm. Any new or broken Mac.
./setup.sh -y       # same, every question answered yes
./setup.sh check    # read-only report
./setup.sh plan     # every command install would run, nothing changed
```

## One app

```bash
./setup.sh apps lens        # or bansho | twigly | murmur (several: apps lens twigly; none: all four)
./setup.sh plan apps lens   # what that would run, nothing changed
```

The browser downloads the release zip into `~/Downloads` (sign in to GitHub for private repos); old copies there are
listed and you're asked before they're deleted. The install replaces `/Applications/<App>.app`; your settings in
`~/external` are never deleted or overwritten.

This Mac's choices (worktrees on prefix+n, default session name, sudo cache) live in `~/external/dotfiles.toml`, made from
`dotfiles.example.toml`. Repos live at `~/src/<repo>` (dotfiles is the exception). Rules shared with bansho, twigly, murmur and lens:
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

Rex's own picker (`rex.ui.pick`, same look as prefix+w and prefix+a). Rows (`rex/pick.sh --suggest`): the default name `~/jira/YYYY_MM_DD_{a-z}` first
(pattern: `new-session-default` in `~/external/dotfiles.toml`), `~/jira` folders, Jira tickets from Bansho's polled data (any `*jira*`/`*ticket*`/`*issue*` json
under `~/.config/bansho`; skipped when absent), zoxide/sesh folders. `⏎` on a row uses it; text that matches no row is used as typed (plain names go under
`~/jira/`, file paths open or create that directory directly). Last row "Worktrees for new names: on/off" flips `worktree_on_create`.
A new plain name then asks worktrees y/n (only while unset) and the repos (all ticked). Test without Rex: `rex/test_newsession.sh`.

## Subcommands

```bash
./setup.sh deps              # brew install every missing dependency
./setup.sh install           # everything, no questions
./setup.sh fix               # symlinks + ~/external placeholders
./setup.sh node              # mdgen node helpers (npm output on screen)
./setup.sh apps [NAME|ZIP]   # one app or all four (see "One app" above; each app's own setup.sh does its steps)
./setup.sh remote HOST       # vim clipboard on an ssh box
./setup.sh sudo-cache        # one sudo password lasts 60 min in every terminal
./setup.sh logs [NAME]       # every log file; NAME (dotfiles, mdgen, bansho, twigly, murmur, lens): its last 40 lines
./setup.sh test              # markdown regression check
```

