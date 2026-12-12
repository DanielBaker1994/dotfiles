# mdgen Capabilities & Authoring Reference

Single tool (`~/.dotfiles/markdown_generator/mdgen.py`, shell wrapper `mdgen` in `bash/external.sh`) turns Markdown into **HTML/PDF/PNG**, **Outlook-safe email**, or **Confluence storage format**.

## Commands & Neovim keys
- `mdgen email NOTE.md [OUT] [--open] [--no-clipboard] [--lint]`
  - Builds `OUT.email.html` + `OUT.eml` (`X-Unsent: 1`, deduplicated inline CID PNGs, attachments) and copies rich HTML to the macOS clipboard.
  - `--open` launches `OUT.eml` directly as an editable draft in Legacy Outlook for Mac.
  - Neovim: `<leader>mdr` / `:EmailPolish [note]` (Claude in Rex session `email` polishes the file in place; rules in `email_agent/CLAUDE.md`), `<leader>mde` (build + open Outlook draft, also on the clipboard for replies).
- `mdgen preview NOTE.md [OUT_DIR] [--slice N] [--open]` — local Outlook visual & DOM audit harness: renders side-by-side PNGs of **Outlook Web / New Outlook (real Microsoft RoosterJS paste)**, **Classic Outlook (Word engine simulator)**, **Raw `.eml` (CID-resolved)**, and **Outlook Dark Mode**, plus `audit.json` (`caniemail`, paste survival, `.eml` integrity) without touching the clipboard.
- `mdgen build NOTE.md [OUT] [--open html|pdf|none] [--html-only]` — `OUT.html` + `.pdf` + `.png` (`<leader>mdo`).
- `mdgen confluence NOTE.md [OUT]` — `OUT.confluence.html` + `.confluence/` attachments + `.json` (`<leader>mdc`).
- Legacy shell aliases: `EXTERNAL_BUILD_EMAIL`, `EXTERNAL_BUILD_AND_OPEN_PDF`, `EXTERNAL_BUILD_CONFLUENCE`.

## YAML front matter
```yaml
---
to: priya@company.com, ops@company.com   # string or YAML list (email)
cc: lead@company.com                     # string or YAML list (email)
bcc:                                     # string or YAML list (email)
subject: "Orders backfill: hold prod run" # email Subject header (quote if it has ':'; does NOT add <h1>)
preheader: "Hold prod run until index lands" # hidden inbox preview snippet (.eml only; omitted from clipboard paste)
signature: work                          # appends ~/.config/markdown_generator/signatures/<name>.md (email)
theme: executive                         # light email themes: executive, paper, catppuccin-latte, gruvbox-light, solarized-light, rose-pine-dawn
attach:                                  # file path(s), ~ or relative to .md (email)
  - ./query-plan.csv
---
```
- **Email note:** Dark themes (`tokyo-night`, `dracula`, `nord`, `terminal`, `catppuccin-mocha`, `gruvbox-dark`, `solarized-dark`, `rose-pine`) automatically fall back to default light in email — omit `theme:` or use a light theme (`executive` is the crisp business default).
- **PDF/HTML-only front matter** (ignored/stripped in email): `toc: true`, `numbered: true`, `footer: ...`, `paper: a4`, `clean: true`, `::: pagebreak`.

## Outlook-safe Markdown building blocks
All blocks below are tested against Legacy Outlook (Word engine), Outlook Web, and Gmail:

1. **Metric tiles (`::: stats`)** — horizontal KPI cards (great for 2–4 headline numbers in status updates):
   ```markdown
   ::: stats
   - **38%** p95 latency
   - **99.97%** uptime
   - **12** services
   :::
   ```

2. **Semantic callouts (`::: KIND` or `::: {.KIND title="Custom Title"}`)** — tinted box with colored left accent bar. The label is generated automatically; **do not repeat the label inside the text**.
   - Kinds: `tldr`, `summary`, `decision`, `action`, `risk`, `breaking`, `deprecated`, `rollback`, `perf`, `question`, `example`.
   ```markdown
   ::: decision
   Ship the index on Thursday rather than partitioning the table.
   :::
   ```

3. **GitHub alerts (5 exact types)** — `> [!NOTE]`, `> [!TIP]`, `> [!IMPORTANT]`, `> [!WARNING]`, `> [!CAUTION]` (or `::: warning` / `::: {.warning title="..."}`).

4. **Status badges (inline pill chips)** — ideal in status tables or next to milestone lines:
   - `<span class="badge ok">Shipped</span>` (green)
   - `<span class="badge warn">At risk</span>` (amber)
   - `<span class="badge bad">Blocked</span>` (red)
   - `<span class="badge info">In review</span>` (blue)
   - `<span class="badge muted">Deferred</span>` (grey)
   - `<span class="badge accent">New</span>` (purple)

5. **Tables & CSV fences** — standard GFM pipe tables, or a ```` ```csv ```` / ```` ```tsv ```` fence (auto-converted to a styled table; first row = header).

6. **Task lists** — `- [x] done` / `- [ ] todo` (rendered as clean `☑` / `☐` lines with no stray bullets).

7. **Code & diff blocks** — fenced with language tag (```` ```sql ````, ```` ```bash ````, ```` ```python ````, ```` ```lua ````, ```` ```cpp ````, ```` ```diff ````, ```` ```log ````, ```` ```file ````, ```` ```json ````, ```` ```yaml ````). Rendered as a 2-row card with a crisp 2× PNG language icon + colored accent stripe + language label (no Nerd Font needed by recipients); `diff` highlights `+`/`-`/hunks and `log` highlights `[ERROR]`/`[WARN]`/`[INFO]`/`[OK]`/`[DEBUG]`. Use inline `` `code` `` for identifiers, tables, paths, flags.

8. **Diagrams & math (auto-rendered to 2× inline PNGs in email)**:
   - ```` ```mermaid ```` (flowchart, sequence, state, gantt, etc.), ```` ```dot ```` / ```` ```graphviz ````, ```` ```d2 ```` — **write nodes & edges only; never hardcode colors** (auto-themed from `theme:`).
   - `$inline$` and `$$display$$` TeX math (currency like `$5` stays plain text).

9. **Images** — `![](~/path/to/img.png)` or relative paths (resolved from `.md` folder or `$ASSET_PICTURES_DIRECTORY_GLOBAL`, auto-sized for Outlook, oversized opaque photos automatically downscaled & JPEG-compressed to keep `.eml` and clipboard payloads small).

10. **CTA buttons** — `[Open Runbook](https://...){.button}` (variants: `.secondary`, `.ok`, `.warn`, `.bad`). Put buttons on **their own paragraph** (never mid-sentence) so they render as full bulletproof Outlook table-cell buttons (multiple buttons on one line sit side-by-side).

11. **Zero-image progress bars (`::: progress`), bar charts (`::: chart`), sparklines (`::: sparkline`) & milestone steppers (`::: steps`)** — pure HTML table cells (work even when images are blocked, Dark Mode native, clean ASCII/Unicode fallback in `text/plain`). Every bullet in `progress`/`chart`/`sparkline` must use `- Label: value`; `steps` uses `- [x]` (done), `- [>]` (active), `- [ ]` (pending):
    ```markdown
    ::: progress
    - Database migration: 80%
    - API cutover: 3/5
    :::

    ::: chart
    - Direct traffic: 4,200
    - Organic search: 3,100
    :::

    ::: sparkline
    - Weekly deploys: 12, 19, 15, 27, 24, 31, 38
    :::

    ::: steps
    - [x] Design
    - [>] Canary
    - [ ] Rollout
    :::
    ```
    (`::: progress` accepts optional `.ok`, `.warn`, `.bad`, `.info` color variants.)

12. **Side-by-side columns (`:::: columns` / `::: column`)** — renders as a percentage-width 1-row table in Outlook and flexbox in HTML/PDF.

13. **Structured `text/plain`** — automatically generated with preserved link URLs (`label (url)`), aligned tables, `[x]`/`[ ]` tasks, and ASCII bars for progress/charts.

## Restraint rule (match format to weight)
- **Quick / routine email (1–5 sentences):** Plain prose + optional short bullet list. Do NOT add `theme:`, callout boxes, stats tiles, buttons, progress/charts, or badges to a casual note.
- **Status update / technical writeup / exec summary:** Pick at most 1–2 visual blocks that genuinely fit the draft's existing data (`::: tldr` or `::: stats` for headline metrics, `::: progress`/`::: chart`/`::: sparkline`/`::: steps` only when real numbers/series/milestones are present, standalone `{.button}` for a primary action link, tables + `<span class="badge ...">` for status rows, `::: decision` / `::: risk` / `> [!WARNING]` for critical callouts, `- [ ]` for action items). Never invent numbers or percentages to fill a visual block.
