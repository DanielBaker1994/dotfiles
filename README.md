# dotfiles

```bash
./setup.sh          # checks everything, asks before each fix (answer a = yes to all). Run this on any new or broken machine.
./setup.sh -y       # same, every question answered yes
./setup.sh check    # read-only report
```

## The rule

**`setup.sh` is the only setup script.** No `install.sh`, `bootstrap.sh`, `*-update.sh`, Makefile,
Brewfile or brew list next to it. `./setup.sh check` fails if one shows up.

- **New tool** a config or script needs: add one line to `DEPS` at the top of `setup.sh`
  (`command|brew formula|what needs it`). `check` then reports it, `./setup.sh` offers to install it.
- **New install/build step**: add a subcommand to `setup.sh`, check it in `check`, and ask about it
  in the interactive run.

## Subcommands

```bash
./setup.sh deps              # brew install every missing dependency
./setup.sh install           # everything, no questions
./setup.sh fix               # symlinks + ~/external placeholders
./setup.sh build             # herdr-pick
./setup.sh node              # mdgen node helpers (npm output on screen)
./setup.sh apps [twigly|ZIP] # bansho, twigly, murmur from GitHub releases
./setup.sh remote HOST       # vim clipboard on an ssh box
./setup.sh sudo-cache        # one sudo password lasts 60 min in every terminal
./setup.sh test              # markdown regression check
```
