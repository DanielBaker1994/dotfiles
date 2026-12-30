<div class="doc executive"></div>

# Markdown Examples
Paired raw → rendered examples

----

# Markdown: raw-before-rendered examples



## Alerts

GitHub alerts: exactly five types (NOTE, TIP, IMPORTANT, WARNING, CAUTION),
rendered by GitHub, nvim (render-markdown) and pandoc `-f gfm` without a filter.
Any other `[!TAG]` stays a plain blockquote.


> [!NOTE]
> NOTE on a very long line still going 1233456788 abcdedfghighklmonopyerstuvwxyz
>
> `~/.config/markdown_generator/friendly_document_styling.css`


> [!TIP]
> TIP on a very long line still going 1233456788 abcdedfghighklmonopyerstuvwxyz


> [!IMPORTANT]
> IMPORTANT: key information needed to succeed.


> [!WARNING]
> WARNING on a very long line still going 1233456788
>
> A blank `>` line starts a new paragraph; a plain newline joins lines.


> [!CAUTION]
> CAUTION I wanted two lines.
> But this renders on one line.
>
> But this renders on a new line.



----


## Bash


```bash
mapfile -t brew_list < <(brew list --cask && brew list --installed-on-request)
for b in "${brew_list[@]}"; do
    echo "$b" >>.brew_install_list.txt
done
```

----

## Python


```python
if 5 > 2:
    print("Five is greater than two!")
```

----

## Lua


```lua
local dirs = { vim.fn.stdpath('config') }
for _, p in ipairs(parts) do
    if p:match("%S") then table.insert(dirs, p) end
end
return dirs
```

----

## cpp 


```cpp
#include <iostream>
int main(){ std::cout << "hello"; }
```

----

## Log block

```log
[INFO] starting worker pool (workers=4)
[OK] connected to primary db in 12ms
[WARN] retry budget at 80% for shard-3
[ERROR] timeout waiting for lock on orders_2026
[DEBUG] backoff=250ms attempt=2
```

----

## File block


```file
/path/to/some/file.txt
~/.config/markdown_generator/friendly_document_styling.css
```

----

## Diff, SQL & JSON blocks

```diff
@@ -18,3 +18,4 @@
-max_connections: 100
+max_connections: 250
+pool_timeout: 5s
```

```sql
SELECT o.id, o.total, c.email
FROM orders o
JOIN customers c ON c.id = o.customer_id
WHERE o.created_at >= '2026-11-01'  -- 4.2M rows
ORDER BY o.total DESC;
```

```json
{
  "service": "orders-backfill",
  "workers": 4,
  "dry_run": false
}
```

----

## Image




![](~/.dotfiles/doc/RenderedPhotoExample.png)




----

## Table


| Column1 | Column2 | Column3 |
| ------- | ------- | ------- |
| Item1.1 | Item2.1 | Item3.1 |
| Item1.2 | Item2.2 | Item3.2 |

----

## Nested list

- header_level_one
    - header_level_two
        - header_level_three




### Numbered list

1. first
2. second
3. third



----

## Inline code, links, shortcuts & plain quotes

Here is `inline code` rendered as a chip, next to [a link to pandoc.org](https://pandoc.org),
<mark>highlighted text</mark>, ~~strikethrough~~, superscript x<sup>2</sup>, keyboard shortcuts
<kbd>Cmd</kbd>+<kbd>V</kbd> / <kbd>&lt;leader&gt;mde</kbd>, and a footnote[^demo].

> A plain blockquote without a `[!NOTE]`-style first line keeps standard markdown
> styling: muted text behind a soft blue left bar.

<details>
<summary>Expandable details block (collapsible on web; open in PDF &amp; email)</summary>

Hidden context, verbose stack traces, or secondary notes live cleanly inside `<details>`.

</details>

[^demo]: Footnotes collect automatically at the bottom of HTML, PDF, and email output.

----


## Example: Headers (H1 / H2 / H3)

# Example Header One

## Example Header Two

### Example Header Three

----

## The build pipeline (`<leader>mdo`)

`EXTERNAL_BUILD_AND_OPEN_PDF SRC.md OUT` (`~/.dotfiles/bash/external.sh`) writes
`OUT.html` (self-contained: images embedded, safe to send), `OUT.pdf` and
`OUT.png` next to the markdown:

```text
pandoc -f gfm+definition_lists+fenced_divs+attributes+implicit_figures
  → document.lua   front matter, title, TOC, numbering, code labels, task lists,
                   ::: callouts, csv/svg fences, page breaks
  → render.lua     ```dot ```d2 ```mermaid and $math$ → SVG (cached)
  → .html (screen.css / screen.js: copy buttons, # permalinks)
  → weasyprint .pdf → pdftoppm .png (background)
```

nvim: `<leader>mdo` build + open HTML · `<leader>mde` build Outlook `.eml` + clipboard · `<leader>mdr` AI polish · `<leader>mdc` Confluence · `<leader>mdi` insert snippet.
CLI: `mdgen preview FILE.md` renders Outlook Web (real RoosterJS paste), Classic Word, Raw `.eml`, and Dark Mode side-by-side PNGs + audit.
Warnings (missing image, bad mermaid / math) arrive as a WARN notification
even when the build succeeds. `MDGEN_OPEN=html|pdf|none` picks what opens when
run from a shell.

> [!NOTE]
> `--include-in-header` / `--include-after-body` insert files VERBATIM, so the
> CSS files carry their own `<style>` wrapper and `screen.js` its own
> `<script>`. pandoc's own default CSS is off (`-M document-css=false`; `-V`
> does NOT work): every rule is in `friendly_document_styling.css`.

## Front matter = build options

```yaml
---
title: Q3 Platform Review     # becomes the title if the body has no `# Title`
subtitle: For Leadership      # (else "author · date") → the subtitle line
theme: tokyo-night            # same as <div class="doc tokyo-night">
footer: Confidential          # PDF footer (left); "Page n of N" on the right
clean: true                   # copy-friendly PDF: no icon-font glyphs
toc: true                     # contents box (PDF: with page numbers); or a depth 2 / 3
numbered: true                # 1 / 1.1 / 1.1.1 headings (TOC too)
paper: a4                     # default letter; also "a4 landscape"
---
```

Snippets: `markdown_frontmatter_doc` (every option) and `markdown_doc_report`
(a whole report).

## Mermaid and math

```mermaid
flowchart LR
  A[Markdown] --> B[pandoc] --> C{Mermaid / math?}
  C -->|yes| D[render.mjs]
  C -->|no| E[HTML]
  D --> E --> F[PDF]
```

Inline $E = mc^2$, or a display block:

$$
\sum_{k=1}^{n} k = \frac{n(n+1)}{2}
$$

Both run in ONE node process per build (`markdown_generator/render.mjs`):
MathJax for TeX, mermaid-cli + headless Chrome for diagrams, with the
"classic" look and SVG-text labels because weasyprint can't draw
`<foreignObject>`. Colors follow the document's theme, like dot / d2. The
node packages (~500MB) live OUTSIDE the dotfiles in
`~/.local/share/markdown_generator`, installed on first use by
`EXTERNAL_MARKDOWN_NODE_SETUP` (re-runs when `markdown_generator/package.json`
changes; uses Google Chrome.app instead of downloading Chromium). A bad diagram
is a red box with mermaid's message. Prices like $5 and $10 stay text.
Snippets: `markdown_mermaid_*` (flowchart, sequence, state, er, class, gantt,
pie, mindmap, timeline), `markdown_math_inline`, `_math_block`, `_math_aligned`.

## Report & email building blocks

::: tldr
Lead with the conclusion: `::: tldr` / `::: summary`.
:::

[Approve Cutover](https://example.com/approve){.button .ok} [Open Runbook](https://example.com/runbook){.button} [View Diff](https://example.com/diff){.button .secondary} [Hold](https://example.com/hold){.button .warn} [Rollback](https://example.com/rollback){.button .bad}

::: stats
- **38%** p95 latency
- **99.97%** uptime
- **12** services
:::

### Milestone stepper (`::: steps`)

::: steps
- [x] Design review
- [x] Staging soak
- [>] Prod canary
- [ ] Full rollout
:::

### Progress meters (`::: progress`)

::: progress
- Database migration: 80%
- API gateway cutover: 3/5
- Worker fleet upgrade: 100%
- Legacy proxy drain: 15%
:::

### Horizontal bar chart (`::: chart`)

::: chart
- Direct API: 4,200 req/s
- Mobile SDK: 3,150 req/s
- Web dashboard: 1,480 req/s
- Webhooks: 620 req/s
:::

### Sparklines (`::: sparkline`)

::: sparkline
- Weekly deploys: 12, 19, 15, 27, 24, 31, 38
- Error rate (ppm): 42, 35, 28, 30, 18, 12, 9
:::

### Two-column layout (`:::: columns`)

:::: columns
::: column
#### What shipped
- Zero-downtime shard migration
- Automated canary rollback
- Read-replica failover verified

::: action
Confirm final DNS TTL cutover with Infra.
:::
:::
::: column
#### Open risks
- Shard-3 tail latency spikes at 09:00 UTC
- Legacy webhook consumer still on v1

::: {.risk title="Custom title"}
Any callout or alert as a fenced div: `::: risk`, `::: warning`,
`::: {.decision title="…"}`.
:::
:::
::::

### Status badges & semantic callouts

| Service | Status | Owner |
| --- | --- | --- |
| Auth API | <span class="badge ok">Shipped</span> | Dan |
| Billing worker | <span class="badge warn">At risk</span> | Priya |
| Legacy proxy | <span class="badge bad">Blocked</span> | Infra |
| Search index | <span class="badge info">In review</span> | Sam |
| Old cron | <span class="badge muted">Deferred</span> | Ops |
| Telemetry v2 | <span class="badge accent">New</span> | Platform |

::: decision
Keep PostgreSQL partitioning on monthly boundaries rather than sharding early.
:::

::: breaking
v1 webhook payload removes `legacy_id` starting May 1.
:::

::: rollback
Set `USE_NEW_ROUTER=0` and redeploy release `2026.12.01`.
:::

```csv
Block,Syntax
Metric tiles,::: stats + a bullet list of **number** label
CTA buttons,[Label](url){.button} (.secondary .ok .warn .bad)
Progress meters,::: progress + "- Label: 80%" or "3/5"
Bar charts,::: chart + "- Label: 4,200 req/s"
Sparklines,::: sparkline + "- Series: 12, 19, 15, 27"
Milestone stepper,::: steps + "- [x] Done" / "- [>] Active" / "- [ ] Next"
Two columns,:::: columns / ::: column
Captioned image,![caption](img.png){width=60%}
CSV table,```csv fence (first row = header)
Page break,::: pagebreak or \newpage
```

- [x] Task lists are drawn boxes (weasyprint can't draw checkboxes)
- [ ] Every code fence gets an icon + language label (nvim-web-devicons glyphs)

Term
: Definition lists work too.

## Document templates (one marker restyles everything)

Front matter `theme: NAME`, or one line anywhere in the markdown (nvim snippets
`markdown_doc_tokyo_night`, `_paper`, … one per template):

```html
<div class="doc tokyo-night" data-foot="Confidential"></div>
```

- `# Title` = page-1 title and the running header on pages 2+; the paragraph
  right under it = subtitle (header, right). `data-foot` / `footer:` = footer
  text; the footer's right side is "Page n of N".
- No marker = the plain style. Templates live ONLY in
  `markdown_generator/friendly_document_styling.css` (palette vars `--p-*`,
  `--t-*`, `:root:has(.name)`). New template = copy a `:root:has(.name) { … }`
  palette block; render.lua picks it up automatically.

Templates: `tokyo-night` `paper` `executive` `terminal`, plus researched
palettes (official hex values) `catppuccin-mocha` `catppuccin-latte` `dracula`
`nord` `gruvbox-dark` `gruvbox-light` `solarized-dark` `solarized-light`
`rose-pine` `rose-pine-dawn`.

## Developer callouts, badges and the insert picker

Callouts (`::: KIND`, or `<div class="callout KIND">`, a blank line, markdown,
a blank line, `</div>`): `summary` `tldr` `decision` `risk` `breaking`
`deprecated` `action` `example` `question` `rollback` `perf`. The label is
drawn by the CSS (override with `{title="…"}`) — don't repeat it in the text.
Badges: `<span class="badge ok">Shipped</span>` (`ok warn bad info muted
accent`). ` ```diff ` colors removed / added / hunk lines.

nvim insert picker (`nvim/lua/user/snippet_picker.lua`): `<leader>mdi` or
`:Insert` — fuzzy search over every snippet, grouped by `category`, with a
preview. Type `3x4` for a table (3 body rows x 4 columns), `clipboard` to turn
copied CSV / TSV into a table. Skeleton snippets: `markdown_doc_report`,
`_adr`, `_postmortem`, `_runbook`, `_pr`, `_status`, `_professional`, plus
`markdown_api_endpoint`, `markdown_changelog_entry`.

## Diagrams (Graphviz, D2, Mermaid)

```dot
digraph G {
  rankdir=LR;
  Markdown -> Pandoc -> Email [label="mdgen"];
  Pandoc -> PDF;
  Pandoc -> Confluence;
}
```

` ```dot ` / ` ```graphviz ` (Graphviz), ` ```d2 ` and ` ```mermaid ` fences
become diagrams coloured from the document's style (no style = the plain
palette). Filter: `markdown_generator/render.lua`. Needs `brew install graphviz
d2` (mermaid: see above). Don't write colors in the diagram — write nodes and
edges only. A syntax error renders as a red box with the tool's message and
your own line number. Snippets (category Diagrams): `markdown_dot_*`,
`markdown_d2_*`, `markdown_mermaid_*`. Cached by content in
`~/.cache/markdown_generator` (bump `VERSION` in render.lua after changing its
output).

## Copy buttons and permalinks (screen only)

`screen.js` wraps each `<pre>` in `<div class="codeblock">` (`display: flex`)
with the copy button as a sibling on the left — never an overlay, so the code
stays selectable. Hovering an h2–h6 shows a `#` permalink; Cmd+P opens every
`<details>` first. weasyprint runs no JS, so the PDF is unaffected.

> [!TIP]
> - The clipboard API needs a real user gesture: programmatic `.click()`
>   silently hangs; a real mouse click works (`execCommand("copy")` fallback).
> - Firefox gotcha: `open file.html` reuses the existing tab WITHOUT
>   reloading - after regenerating HTML you must Cmd+R to see changes.

----

## Telescope search filters

`<leader>sg` (grep), `<leader>sf` (files) and `<leader>sq` (quickfix files),
from `nvim/lua/user/telescope.lua`. Result counts below are real, from a run in
`~/.dotfiles`.

> [!IMPORTANT]
> The live grep prompt is an rg pattern, so `!word` does **not** exclude there:
> `vim.notify !WARN` searches for that literal text and finds **0**. Press
> `<C-Space>` first, then filter.

### Grep, then filter with `<C-Space>`

| Steps | Results |
| ----- | ------- |
| `<leader>sg`, type `vim.notify` | 60 |
| `<C-Space>`, then `!WARN` | 44: drops lines containing WARN |
| `!WARN !ERROR` | 31: drops both |
| `!telescope.lua` | 52: paths match too, so this drops that file |
| `'WARN !telescope` | 12: WARN lines, not in telescope files |

### File search: filters work straight away

| Prompt | Results |
| ------ | ------- |
| `lua` | 39 |
| `lua !user` | 29: drops anything with `user` in the path |
| `lua  !**/user/**` | 29: same files, using an rg glob after two spaces |

### Filter syntax

| You type | Meaning | Where it works |
| -------- | ------- | -------------- |
| `word` | loose match (letters in order) | after `<C-Space>`, `sf` |
| `'word` | exact text | after `<C-Space>`, `sf` |
| `!word` | exclude exact text | after `<C-Space>`, `sf` |
| `^word` / `word$` | starts / ends with | after `<C-Space>`, `sf` |
| `foo  !glob` | rg skips those files (two spaces) | live `sg` and `sf` |

### Narrowing across grep and files

1. `<leader>sg`, type `vim.notify` → 60 lines.
2. `<C-Space>`, type `'WARN` → 16 lines. Title: `Grep Files › vim.notify`.
3. `<C-t>` → file search over just those files: `Find Files (8 files from grep)`.
4. Type `user` → 6 files.
5. `<C-t>` → grep with an empty prompt, listing those 6 files. Type a new pattern to search only them.

> [!TIP]
> - `<C-Space>` again stacks another filter. Extra words in one prompt do the
>   same but stay editable (backspace widens again).
> - `<M-u>` in grep: matching lines ↔ files with match counts.
> - `<leader>sR` reopens any of the last 10 pickers, so every `<C-t>` stage
>   can be revisited. `<C-Up>` / `<C-Down>` recall earlier prompts.
> - To drop things from grep results: `<C-Space>` then `!word`. To keep rg
>   out of folders from the start: the two-space `!glob`.
