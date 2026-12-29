# Conventions: dotfiles, bansho, twigly, dbVoiceAnywhere, lens, dbDB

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
| Settings, per machine | `~/external/<app>.toml` (or `~/external/<app>/` for several files): never in a repo, never overwritten by an install |
| App-made state | `~/Library/Application Support/<app>/`: rebuilt by the app, never edited by hand. Exception: bansho's `~/.config/bansho`, because its commands.toml runs paths there as shell commands and "Application Support" has a space |
| Logs | `~/Library/Logs/<app>/<app>.log` |
| Cache | `~/Library/Caches/<app>/`: safe to delete any time |
| Installed app | `/Applications/<App>.app`, from the repo's one GitHub release |

- Every config and log is listed in `~/.dotfiles/configs.toml` (paths only). A change in any of these repos that adds, moves or renames
  one updates that file at the same time; `~/.dotfiles/setup.sh check` fails on a missing or unlisted one.
- Code never reads another repo's checkout. An installed app works on a Mac with no clones (the work Mac).
- Every path a program reads or writes outside its repo is listed in that repo's README under "Paths".

## Install

- `make` = developer verbs only: `make`, `make test`, `make install`, `make release`.
- Lens builds need cargo as well as swift (its screenshot helper is Rust).
- Anything that changes a Mac goes through `~/.dotfiles/setup.sh` (one menu, one `check`).
- An app ships its own machine steps as `Contents/Resources/setup.sh` with six verbs: `install` (links,
  login items, launch, one-time moves), `check`, `permissions` (the app raises each macOS prompt itself; see Permissions), `stop`,
  `logs` (prints its log file paths; `./setup.sh logs` lists them all), `uninstall`.
  `setup.sh apps [NAME]` downloads through the browser into `~/Downloads` (asks before deleting old copies), stops the app (any LaunchAgent that names it, then pkill), swaps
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

## Permissions (hard rule)

- Never tell the user to open System Settings, search Privacy & Security, drag the app in or click "+".
- The running app asks macOS itself, so the prompt lists it and the user only flips the switch / clicks Allow:
  `AXIsProcessTrustedWithOptions(prompt)`, `CGRequestScreenCaptureAccess()`, `AVCaptureDevice.requestAccess`.
- If a pane has to open: the exact pane, brought to the front (`aerospace focus --window-id` when AeroSpace runs).
- Hook `permissions` runs that request (e.g. `Lens permissions`), never prints navigation steps.

## Logs

- `~/Library/Logs/<app>/`: one `<app>.log` (line format `2026-12-03T21:14:02 INFO component: message`,
  size-capped), or `YYYY_MM_DD/<component>.log` folders when there are many writers (bansho). Keep about 7 days.
- Errors name the file and the command to rerun.

## Known gaps (fix when touching the code; delete the line when done)

- bansho, twigly, dbVoiceAnywhere: hook `permissions` still prints "Turn ON … in Privacy & Security (drag it in)" and opens a
  pane; make the app raise its own prompt (Permissions rule) and bring the window forward.

- dotfiles: `bash/worktree.sh` still reads an old `export WORKTREE_ON_CREATE=` line from `~/external/.bashrc`;
  delete that fallback once every Mac has run `./setup.sh fix` (it moves the value to `~/external/dotfiles.toml`).
