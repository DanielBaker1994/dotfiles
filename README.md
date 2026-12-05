# dotfiles

```bash
./setup.sh          # menu: every item ✔/✘, pick (enter = every ✘), see the commands, confirm. Any new or broken Mac.
./setup.sh -y       # same, every question answered yes
./setup.sh check    # read-only report
./setup.sh plan     # every command install would run, nothing changed
```

This Mac's choices (worktrees on prefix+n, sudo cache) live in `~/external/dotfiles.toml`, made from
`dotfiles.example.toml`. Repos live at `~/src/<repo>` (dotfiles is the exception). Rules shared with bansho, twigly and murmur:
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

## Subcommands

```bash
./setup.sh deps              # brew install every missing dependency
./setup.sh install           # everything, no questions
./setup.sh fix               # symlinks + ~/external placeholders
./setup.sh build             # herdr-pick
./setup.sh node              # mdgen node helpers (npm output on screen)
./setup.sh apps [twigly|ZIP] # bansho, twigly, murmur from GitHub releases (each app's own setup.sh does its steps)
./setup.sh remote HOST       # vim clipboard on an ssh box
./setup.sh sudo-cache        # one sudo password lasts 60 min in every terminal
./setup.sh logs [NAME]       # every log file; NAME (dotfiles, mdgen, bansho, twigly, murmur): its last 40 lines
./setup.sh test              # markdown regression check
```

## Launcher (`lx` & Ghostty)

`ctrl+shift+p` (global via `aerospace/aerospace.toml`) opens `lx` in a floating Ghostty popup window that runs commands directly and auto-closes when done. `cmd+shift+p` opens Ghostty's own command palette with your entries pinned first (`ghostty/config.ghostty`).

```bash
lx                 # fuzzy menu: palette entries first, then all your shell functions
lx popup           # launch lx in a floating Ghostty popup window
lx tabs            # open Chrome tabs (enter: focus, ctrl-x: close, ctrl-y: copy URL)
lx marks           # Chrome bookmarks (enter: open, ctrl-y: copy URL)
lx hist            # Chrome history (enter: open, ctrl-y: copy URL)
lx ssh             # SSH hosts (~/external/ssh-hosts.txt + ~/.ssh/config + known_hosts; ctrl-a add, ctrl-e edit)
lx clip            # terminal copy log (herdr prefix+f, f ctrl-y, pbcopy)
lx timer [25m tea] # start a timer (macOS notification + sound) or list/cancel active timers
```

## Paths

| Path | Role |
|---|---|
| `~/external/dotfiles.toml` | Per-machine settings (`worktree_on_create`, `sudo_cache`) |
| `~/external/ssh-hosts.txt` | Hand-maintained SSH hosts for `lx ssh` (optional; created on `ctrl-a`/`ctrl-e`) |
| `~/Library/Application Support/lx/` | `lx` state: `clip.log` (terminal copies) and `timers/` |
| `~/Library/Logs/dotfiles/` | Logs (`worktree.log`) |
