# Conventions: dotfiles, bansho, twigly, murmur

One set of rules for the repos `~/.dotfiles/setup.sh` installs. Each repo's `CLAUDE.md` imports this
file (`@~/.dotfiles/CONVENTIONS.md`). Change a rule here, never per repo. Not met yet = **Known gaps**.

```bash
~/.dotfiles/setup.sh check     # reports every gap it can see
```

## Where things live

| What | Where |
|---|---|
| Repos | `~/src/<repo>`, folder named after the app (`~/src/bansho`). `~/.dotfiles` is the only exception |
| Ticket worktrees | `~/jira/<TICKET>/<repo>` (`worktree`, Twigly) |
| Settings a person edits, per machine | `~/external/<app>.toml`: never in a repo, never overwritten by an install |
| App-made state | `~/Library/Application Support/<app>/`: rebuilt by the app, never edited by hand |
| Logs | `~/Library/Logs/<app>/<app>.log` |
| Cache | `~/Library/Caches/<app>/`: safe to delete any time |
| Installed app | `/Applications/<App>.app`, from the repo's one GitHub release |

- Code never reads another repo's checkout. An installed app works on a Mac with no clones (the work Mac).
- Every path a program reads or writes outside its repo is listed in that repo's README under "Paths".

## Install

- `make` = developer verbs only: `make`, `make test`, `make install`, `make release`.
- Anything that changes a Mac goes through `~/.dotfiles/setup.sh` (one menu, one `check`).
- An app ships its own machine steps as `Contents/Resources/setup.sh` with five verbs: `install` (links,
  login items, launch), `check`, `permissions` (privacy panes, one at a time), `stop`, `uninstall`.
  `setup.sh apps` downloads, stops the app (any LaunchAgent that names it, then pkill), swaps
  `/Applications/<App>.app`, runs `install`, and on a signature change resets grants and runs `permissions`.
  Dotfiles holds one line per app (name, repo, zip, App) and changes when an app is added, not when one changes.
  `./setup.sh check` runs every installed app's `check`.
- After every push to main in an app repo: `make release` (one rolling GitHub release).

## Scripts are human first

- Every command that changes the machine goes through `run`: it prints `$ the command`, and on
  failure prints it again to retry by hand.
- One plain command per `run`: no pipes, here-strings or `$(…)` inside it.
- `setup.sh plan` prints every command `install` would run, without running any (hooks too: `DRY=1`).
- The helpers (`ok bad warn dry quote show run try`) are one block, copied byte for byte between the
  `# ---- shared helpers v1` markers in dotfiles and every app hook. `./setup.sh check` flags a copy that drifts.
- Comments: one line + a usage line.

## Logs

- One file per app: `~/Library/Logs/<app>/<app>.log`, line format
  `2026-12-03T21:14:02 INFO component: message`. Keep 7 days.
- Errors name the file and the command to rerun.

## Known gaps (fix when touching the code; delete the line when done)

- bansho: settings in `~/.config/bansho-local/` (target `~/external/bansho/`); app home is
  `~/.config/bansho`; logs in `~/.config/bansho/logs/DATE` and `~/.cache/{ws-*,jira,confluence}*.log`;
  `~/.cache/bansho/config-<hash>.json` never pruned.
- bansho, murmur: no "Paths" section in the README yet.
- twigly: config lookup has 4 fallbacks (`src/config.rs`); target is `~/external/twigly.toml` only. No log file.
- murmur: settings in UserDefaults (not `~/external/murmur.toml`).
- dotfiles: `WORKTREE_ON_CREATE` is a bashrc export in `~/external/.bashrc` (target `~/external/dotfiles.toml`);
  worktree log in `~/.cache/herdr-pick/worktree.log`.
