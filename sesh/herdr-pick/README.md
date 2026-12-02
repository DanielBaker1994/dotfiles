# herdr-pick

The herdr popups in one Rust binary: `prefix+w` (spaces), `prefix+a` (agents)
and `prefix+n` (new space).

## Worktrees

From a shell: `worktree` (the script `bash/worktree.sh`; asks the name, pick repos). The rest of
this section is the optional prefix+n hook.

Turn on per machine by creating `~/external/herdr-pick.json`:

```json
{"worktree": {"on_create": true}}
```

Then in prefix+n type `PAY-1234 bansho twigly`, or from a shell `worktree PAY-1234 bansho twigly`:

    ~/jira/PAY-1234/
    ├── bansho/    worktree of ~/.config/bansho, branch PAY-1234
    └── twigly/    worktree of ~/twigly,         branch PAY-1234

| Setting | Default | What |
|---|---|---|
| `on_create` | `false` | prefix+n makes worktrees for a new name (off = plain folder) |
| `base` | `~/jira` | folder that holds one folder per ticket |
| `twigly_script` | `/Applications/Twigly.app/Contents/Resources/twigly-wt.sh` | Twigly's worktree script |

Only put what differs in `~/external/herdr-pick.json`; defaults are in `sesh/herdr-pick.json`.
`worktree` from a shell works whatever `on_create` is.

- **Binary:** `sesh/bin/herdr-pick` (build: `sesh/build-herdr-pick.sh`, run
  automatically by `workspace_setup.sh`)
- **Entry point:** `sesh/connect-herdr.sh` — a launcher that `exec`s the binary
  (`HERDR_PICK_BIN` overrides the path). herdr's config binds prefix+w to it.
  If the binary is missing it builds it once; when it can't (no cargo, broken
  build) it draws an error box instead of going dead.
- **Config:** `sesh/herdr-pick.json` — *everything* the picker runs, says and
  draws: command argv templates, prompts, hints, table headers, row templates,
  help text, keymaps, sizes, timings, status glyphs, palette + style tokens.
  The code contains no commands or user-facing strings.
- **No fallback:** the old node picker (`herdr-picker.mjs`) and fzf backend
  (`connect-herdr-fzf.sh`) are gone; the Rust binary is the picker.

## Build

    sesh/build-herdr-pick.sh

Offline-first (`cargo build --release --offline`, committed `Cargo.lock`,
deps cached), online retry. Output is copied to `sesh/bin/herdr-pick`
(gitignored).

## What it does

- Modes: spaces (`^s`), all (`^a`), dirs (`^x`); agents via prefix+a (`herdr-pick agents`).
- Fuzzy query with highlight; expand/collapse tabs + splits (`^m`/`^e`);
  sort recent/name/status (`^r`). "recent" is most recently focused first
  (current "here" on top, then the space you came from), read from the last
  plugin's mru file; prefix+a orders agents the same way from agent-mru.
- Preview pane (live `herdr pane read` / `sesh preview`), border labels.
- **Multi-tab preview grid**: a space with several tabs previews one pane per
  tab in a `ceil(sqrt(k))` grid (capped by `ui.preview_grid.max`, default 4,
  shown as `name · N tabs (M shown)` in the border), each cell headed by the
  tab's status icon, number and name. Single-tab spaces keep the normal
  single-pane preview. Set `ui.preview_grid.enabled = false` to always show
  one pane.
- Mouse: click, double-click, wheel, drag a split (⠿) or a whole tab onto a
  workspace (new tab) or a tab (split), with marching-ants drop frame, landing
  preview, edge auto-scroll, result flash, and `^z` undo (single split).
- Keyboard move (`^g`), kill (`^d`), help (`?`).
- New space (prefix+n, `herdr-pick new`): type a path or a name. The space is
  saved to `~/external/sesh-created.toml` (machine-local, imported by
  `sesh.toml`), so it stays in the list as "saved"; `^d` on that row removes it. With
  `"worktree": {"on_create": true}` in `~/external/herdr-pick.json` a new name
  makes Twigly worktrees first (`herdr-pick worktree NAME REPO...` from a shell):

      new space › PAY-1234 bansho twigly

      ~/jira/PAY-1234/
      ├── bansho/    worktree of ~/.config/bansho, branch PAY-1234
      └── twigly/    worktree of ~/twigly,         branch PAY-1234
- `HERDR_PICKER_DRY_RUN=1` logs the herdr move command instead of running it.

## Style

The default view follows the bansho design language (`~/.config/bansho/DESIGN.md`):
the cursor row is a highlight pill with the accent edge (`▌`), status hues
mark agent state, meta is dim, the border label and selection use the accent.
The palette tracks the live bansho theme: `style.palette_source` reads
the `[theme]` section of `~/.config/bansho/commands.toml` and derives
the tonal steps (crust/mantle/surface/outline) from it, falling back to the
values in `style.palette`. Every `style.tokens` entry names a palette colour,
so a bansho theme change recolours all three popups.

## Preview latency

The preview is built to feel instant. How, and the knobs (`behavior`):

- **No idle sleep.** The event loop polls with a short timeout while a list
  or preview fetch is in flight (`poll_active_ms`, default 15 ms), so a
  finished worker is drawn immediately instead of waiting up to
  `poll_idle_ms` (200 ms) for the next tick.
- **Short debounce.** Selection changes wait `preview_debounce_ms` (15 ms)
  before fetching, so holding ↓ doesn't spawn a command per row.
- **Prefetch.** ~`preview_prefetch_delay_ms` (120 ms) after the cursor
  settles, the rows `±preview_prefetch` around it are fetched in the
  background and cached, so the next ↑/↓ is served from cache.
- **Stale-while-revalidate.** Any cached text is drawn the moment the row is
  selected, even past `preview_cache_ms` (3 s); a fresh copy then replaces it
  in the background (scroll position is kept on refresh).
- **Stable cache keys.** Previews are keyed by kind + target (e.g.
  `pane wB:p10`), so they survive list reloads and display changes.
- **One process per fetch.** Preview commands run directly
  (`herdr pane read …`, `sesh preview …`), never through a shell.

Measured: `herdr pane read` ~5 ms, `sesh preview` ~10–20 ms, so a cold row
costs ~20–40 ms end to end; a prefetched row is immediate.

