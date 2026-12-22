# Shell, Starship, Rex & Neovim Cheatsheet

Quick reference for the power features wired into [zsh/.zshrc](../zsh/.zshrc), [zsh/.zprofile](../zsh/.zprofile), [starship/starship.toml](../starship/starship.toml), [rex/init.lua](../rex/init.lua), and [nvim/lua/user/cd.lua](../nvim/lua/user/cd.lua).

---

## Zsh Keybindings (ZLE)

| Key | What it does |
| --- | --- |
| `Alt-Q` | **Stash command (`push-line-or-edit`)**: halfway through typing a command, stash it, run a quick check (`ls`, `git status`), and your half-typed command automatically reappears on the next prompt |
| `Alt-D` | **Directory stack jump**: fuzzy-pick from this shell's `AUTO_PUSHD` directory history (`dirs -pl`) with `ls` preview |
| `Alt-G` | **Git changed files**: fuzzy-pick modified/untracked files with live `git diff` / `bat` preview and insert paths at cursor (Tab multi-selects) |
| `Alt-S` | **Toggle `sudo `** at the start of the current command line |
| `Alt-.` | **Insert last argument** of previous command in vi-insert mode (repeat to cycle backwards) |
| `Ctrl-T` | **Fuzzy-insert file path** (`fd`) with right-hand `bat` preview (`Ctrl-Y` copies absolute path) |
| `Alt-C` | **Fuzzy-`cd`** into any nested directory (`fd --type d`) with `ls -la` preview (`Ctrl-Y` copies absolute path) |
| `f` | **Fuzzy-open file in `nvim`** with right-hand `bat`/`ls` preview (`Ctrl-Y` copies absolute path) |
| `Ctrl-R` | **Fuzzy history search** (`Ctrl-Y` copies highlighted command to clipboard) |
| `Ctrl-Z` | On empty prompt: runs `fg` (instant toggle between `nvim` and shell) |
| `Ctrl-Y` | Accept full autosuggestion |
| `Ctrl-Shift-W` | Accept **single word** of autosuggestion (`Alt-f` / `Alt-Right` also work) |
| `Esc` then `v` | Edit the current command line in `nvim` |

---

## History, git pickers, ticket env (atuin, fzf-git, delta, direnv, eza)

| Keys / command | What you see |
| --- | --- |
| `Ctrl-R` | atuin full-screen search: command, folder, exit code, duration. `Ctrl-R` again cycles global / host / session / **directory**. `Enter` runs, `Tab` pastes to edit |
| `git show ` then `Ctrl-G Ctrl-H` | commit picker with diff preview; `Enter` inserts the hash. `Ctrl-G Ctrl-S` stashes, `Ctrl-G Ctrl-T` tags, `Ctrl-G Ctrl-B` branches, `Ctrl-G Ctrl-F` files |
| `git diff` / `git show` | delta: highlighted code, line numbers, changed words marked. `n`/`N` jump between files; `git diff --side-by-side` |
| `ll` / `lt` | eza: long list with git column (M modified, N new) / two-level tree minus .gitignore'd |
| `cat x.png` / `bat x.jpg` | the picture itself, in the terminal (piped or `svg`: normal output). `Ctrl-T`, `f`, `Alt-G` and `<Tab>` previews show pictures too |
| `git status` | you-should-use prints `Found existing alias for "git status". You should use: "gs"` |
| (after Enter) | transient prompt: the finished prompt collapses to `❯ command` |

**direnv ticket env.** `worktree` and prefix+n write `~/jira/<TICKET>/.envrc` and allow it. Any shell below that folder gets
`$TICKET` and `$JIRA_TICKET_URL` (nvim, `claude`, scripts inherit them); `cd` out and they unload. The prompt shows `env on/ok`.

```bash
ticketenv                        # backfill .envrc in every ~/jira/<TICKET> (or just the one you are in)
echo 'API_KEY=abc' > ~/jira/PAY-1234/.env.local   # per-ticket extras, KEY=VALUE, no approval needed, picked up on the next prompt
direnv allow                     # a repo's OWN .envrc runs only after this (never auto: a PR branch could ship one)
```

---

## Zsh Globbing (`GLOB_STAR_SHORT` + `EXTENDED_GLOB` + `NUMERIC_GLOB_SORT`)

| Pattern | Matches |
| --- | --- |
| `ls **.lua` | All `.lua` files recursively (`GLOB_STAR_SHORT` expands `**.lua` → `**/*.lua`) |
| `ls ***.lua` | Same, following symlinks (`***/*.lua`) |
| `ls **.lua~*test*` | All `.lua` files recursively, excluding anything matching `test` |
| `ls *(om[1,5])` | 5 most recently modified entries (`o` = order, `m` = mtime) |
| `ls *(.)` / `ls *(/)` / `ls *(@)` | Files only / directories only / symlinks only |
| `ls ^*.md` | Everything except `.md` files |
| `ls *(Lm+10)` | Files larger than 10 MB |
| `mmv '*.txt' '*.md'` | Batch rename via `zmv` (add `-n` to dry-run first: `mmv -n '*.txt' '*.md'`) |

---

## Zsh Shortcuts, Named Dirs & Aliases

- **Named directories (`hash -d`)**: `~dot` (`~/.dotfiles`), `~jira` (`~/jira`), `~src` (`~/src`), `~ext` (`~/external`)
  - Works anywhere with completion: `cd ~jira/<Tab>`, `nvim ~dot/rex/init.lua`, `cp foo ~src/bansho/`
- **Suffix aliases (`alias -s`)**: type a path and press Enter to open it directly
  - Code/text (`md`, `txt`, `lua`, `yml`, `yaml`, `toml`, `json`, `sh`, `zsh`, `py`, `rs`, `go`, `ts`, `js`, `css`, `sql`) → `nvim`
  - Media/docs (`pdf`, `html`, `png`, `jpg`, `jpeg`, `webp`) → `open`
- **Global pipe aliases** (usable anywhere on a line, e.g. `git diff G foo B` or `cmd NE C`):
  - `C` → `| pbcopy`
  - `J` → `| jq`
  - `L` → `| less`
  - `G` → `| rg`
  - `B` → `| bat --style=plain`
  - `H` → `| head`
  - `T` → `| tail`
  - `NE` → `2>/dev/null`
- **Shell `lazygit` wrapper**: typing `lazygit` with no args in a multi-repo parent folder (`~/src`, `~/jira/<folder>`) opens the `fzf` repo picker instead of asking to `git init`.
- **`HIST_VERIFY`**: `!!` or `!$` expands onto the command line for review before executing.

---

## `fzf-tab` Context Previews (Press `Tab`)

- `git checkout/switch/merge/rebase/log/diff <Tab>` → live `git log --graph` / `git diff` preview
- `kill <Tab>` → live `ps` details (PID, CPU, MEM, elapsed time, full command)
- `cd <Tab>` / `z <Tab>` → live directory listing
- `$VAR<Tab>` / `export <Tab>` → live value of the variable
- Any file/folder `<Tab>` → the picture, `bat` syntax-highlighted preview or `ls -la`
- Inside `fzf-tab` and all `fzf` popups: `^n/^p` and `^j/^k` move down/up, `^y` accepts.

---

## Starship Prompt Legend

- **Left line:** `~/.dotfiles  main *4?1 +120 -15 ✦1 ↕2`
  - ` main` — current git branch (`(REBASING 2/5)` / `(MERGING)` when mid-state)
  - `↑2↓1 *4 +2 ?1 $1` — ahead/behind, modified, staged, untracked, stashed
  - `+120 -15` — live uncommitted diff line counts (`git_metrics`)
  - `✦1` — suspended background jobs waiting for `Ctrl-Z`
  - `↕2` — nested subshell depth (only shown when ≥ 2)
- **Right line:** `⏱ 2s ✘ 1 (venv) 20:41`
  - `⏱ 2s` — command duration (only shown when ≥ 1.5s)
  - `✘ 1` — non-zero exit code / full `pipestatus`
  - `(venv)` — Python virtualenv (only shown when active; global Python version is silenced)
  - `aws:<profile>` / `k8s:<context>` — only shown when active
  - `20:41` — subtle `HH:MM` timestamp

---

## Rex Shortcuts (`prefix = ctrl+b`)

| Key | What it does |
| --- | --- |
| `prefix+g` | Open LazyGit for the pane's repo (instant). Press `prefix+g` or `q` to **hide** (detach) without reloading; `Shift+Q` actually quits |
| `prefix+u` | **Undo close** (`client.undo_close`): reopen the most recently closed pane, tab, or session |
| `prefix+Shift+P` | **Open Listening Port**: scans every Rex pane for listening TCP ports (dev servers) and opens `http://localhost:<port>` |
| `prefix+w` | Session picker (`quick-terminal` is hidden) |
| `prefix+/` | Per-tab scratch terminal (detaches on hide) |
| `prefix+y` | Copy last command output (backed by OSC 133 semantic prompt marks in Zsh) |

---

## Neovim `<leader>cd`

- Inside any `~/jira/<folder>/...`, workspace resolves straight to `~/jira/<folder>` (no Jira prefix regex needed).
- Lists `here` (buffer's dir), `.` (workspace root), all direct child folders under the workspace root, and any zoxide paths inside the workspace.
