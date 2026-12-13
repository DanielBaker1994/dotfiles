# Work Mac Migration Brief: Bash → Zsh (`~/external`)

Hand this file to your agent on the work Mac after pulling `~/.dotfiles`.

## Context

`~/.dotfiles` now runs Zsh as the interactive shell while keeping all standalone scripts (`setup.sh`, `worktree.sh`, `build_deploy.sh`, `logstats.sh`, `rex/*.sh`, `aerospace/bin/*.sh`) in Bash via their `#!/usr/bin/env bash` shebangs.

What changed in `~/.dotfiles`:
- Added `zsh/.zprofile`, `zsh/.zshrc`, `zsh/workflow.zsh` (linked to `~/.zprofile` and `~/.zshrc` by `./setup.sh fix`).
- Added `zsh-autosuggestions` and `zsh-syntax-highlighting` to `DEPS` in `setup.sh`.
- Made `bash/external.sh` Zsh-safe (guarded `export -f` with `[[ -n ${BASH_VERSION-} ]]`).
- Updated `nvim/lua/bash_external/init.lua` to invoke `zsh -lc` instead of `bash -lc`.
- Kept `bash/.bash_profile` and `bash/.bashrc` untouched as a fallback.

> **Important Zsh rule for Neovim:** Unlike Bash, a non-interactive login shell (`zsh -lc`) reads **`~/.zprofile` only** — it does **not** read `~/.zshrc`.
> `zsh/.zprofile` sources `bash/external.sh` and then `~/external/.zprofile` (last), so any work overrides for `PATH`, `JIRA_URL`, `ASSET_PICTURES_DIRECTORY_GLOBAL`, `NVIM_CD_TARGETS`, or `EXTERNAL_PATHS_GLOBAL` **must** live in `~/external/.zprofile`.

---

## Step-by-Step Instructions for the Work Agent

1. **Pull dotfiles, install Zsh plugins, and link `~/.zprofile` + `~/.zshrc`:**
   ```bash
   git -C ~/.dotfiles pull
   ~/.dotfiles/setup.sh deps
   ~/.dotfiles/setup.sh fix
   ```

2. **Inspect the existing machine-local Bash files:**
   - Read `~/external/.bash_profile` and `~/external/.bashrc` (if present).
   - **Do not delete them** — leave them intact as a fallback.

3. **Create `~/external/.zprofile` and `~/external/.zshrc`:**
   - **`~/external/.zprofile`** (login + Neovim `zsh -lc`):
     Move/port `export`s, `PATH` additions, and any overrides of `JIRA_URL`, `NVIM_CD_TARGETS`, `EXTERNAL_PATHS_GLOBAL`, or `BUILD_DEPLOY_SHELL_SCRIPT_PATH` here.
   - **`~/external/.zshrc`** (interactive shell only):
     Move/port work aliases and interactive shell functions here.
   - If `~/external/.bashrc` is already 100% Zsh-compatible (only simple exports, aliases, and POSIX functions), `~/external/.zshrc` can simply `source "$HOME/external/.bashrc"` — otherwise port the functions using the table below.

4. **Verify before switching the login shell:**
   ```bash
   # Syntax check
   zsh -n ~/external/.zprofile ~/external/.zshrc

   # Test Neovim's non-interactive login shell path
   zsh -lc 'echo "JIRA_URL=$JIRA_URL"; NVIM_CD_TARGETS; EXTERNAL_PATHS_GLOBAL'

   # Test interactive login shell + verify work functions load cleanly
   zsh -lic 'type ff close_spaces; echo "OK"'

   # Run dotfiles health check
   ~/.dotfiles/setup.sh check
   ```

5. **Switch the default login shell** (once verified, run interactively in a terminal):
   ```bash
   chsh -s /bin/zsh
   ```
   Open a new Ghostty/Rex tab and confirm the prompt, vi-mode cursor, Tab completion menu, autosuggestions, and work functions all work.

---

## Bash → Zsh Porting Cheat Sheet (for `~/external` Functions)

Most POSIX shell code runs identically in Zsh. Watch for these specific differences:

### 1. Arrays are 1-indexed in Zsh (0-indexed in Bash)
```bash
# Bash
arr=(a b c)
echo "${arr[0]}"
for ((i = 0; i < ${#arr[@]}; i++)); do echo "${arr[$i]}"; done

# Zsh
arr=(a b c)
echo "${arr[1]}"
for item in "${arr[@]}"; do echo "$item"; done   # best: works in BOTH Bash & Zsh
```

### 2. Associative arrays (`declare -A`)
```bash
# Bash
declare -A hosts=([dev]=10.0.0.1 [uat]=10.0.0.2)
for k in "${!hosts[@]}"; do echo "$k -> ${hosts[$k]}"; done

# Zsh
typeset -A hosts=(dev 10.0.0.1 uat 10.0.0.2)
for k in "${(@k)hosts}"; do echo "$k -> ${hosts[$k]}"; done
```

### 3. Unquoted variables are NOT word-split in Zsh
```bash
# Bash (splits $WORDS on spaces)
WORDS="foo bar baz"
arr=($WORDS)             # 3 elements in Bash, 1 element in Zsh!

# Zsh (opt in to word splitting with ${=...})
arr=(${=WORDS})          # 3 elements in Zsh
```

### 4. Reading lines into an array (`mapfile` / `readarray`)
```bash
# Bash
mapfile -t lines < <(some_cmd)

# Zsh
lines=("${(@f)$(some_cmd)}")
```

### 5. `read -p` prompt syntax
```bash
# Bash
read -rp "Host: " host

# Zsh (-p means coprocess in Zsh!)
read -r "host?Host: "
```

### 6. Special variables & builtins
| Bash | Zsh |
| --- | --- |
| `$HOSTNAME` | `${HOST:-$(hostname)}` |
| `${BASH_SOURCE[0]}` | `${(%):-%x}` |
| `${FUNCNAME[0]}` | `${funcstack[1]}` |
| `shopt -s ...` | `setopt ...` |
| `export -f myfunc` | *(remove — Zsh has no `export -f`)* |
| `declare -f myfunc` | `whence -f myfunc` |
| `PROMPT_COMMAND="fn;..."` | `precmd_functions+=(fn)` |

### 7. Escape hatch for complex Bash-only functions
If a work function relies heavily on 0-indexed arrays or Bashisms and isn't worth rewriting:
```zsh
# Option A: run that single function in Bash-emulation mode inside Zsh
my_legacy_func() {
    emulate -L bash
    # ... existing bash body works with 0-indexed arrays & word splitting ...
}

# Option B: move it to a standalone script with #!/usr/bin/env bash
# (e.g. ~/.local/bin/my_tool) — Zsh runs it in Bash automatically.
```
