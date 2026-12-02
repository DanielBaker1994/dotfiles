---
title: Markdown → Confluence
subtitle: Plan for the work computer · written 2026-12-02 · not built yet
toc: 2
---

::: tldr
Not built yet: this computer has no Confluence. When it gets built on the work computer:
**adopt [`mark`](https://github.com/kovetskiy/mark) to publish**, and add one pandoc pass
(`confluence.lua`) that rewrites our markdown extras into the subset `mark` understands. Test
offline with `mark --compile-only` first, then dry-run against the real instance, then publish
to a personal sandbox page.
:::

## Commands (planned, not built yet)

```bash
<leader>mdc                                  # nvim: compile + dry-run, show what would change
EXTERNAL_BUILD_CONFLUENCE note.md note       # → note.confluence.md + PNGs, mark --compile-only
MDGEN_PUBLISH=1 EXTERNAL_BUILD_CONFLUENCE note.md note   # create/update the page
mark check                                   # Cloud or Data Center, and what the token may do
```

Today's working targets, for comparison:

| Key | Function | Output |
|---|---|---|
| `<leader>mdo` / `mdp` | `EXTERNAL_BUILD_AND_OPEN_PDF` | `.html` `.pdf` `.png` |
| `<leader>mde` | `EXTERNAL_BUILD_EMAIL` | `.email.html` `.eml` + clipboard (Outlook) |
| `<leader>mdc` *(planned)* | `EXTERNAL_BUILD_CONFLUENCE` | `.confluence.md` → page |

## How it fits into the markdown pipeline

Every target starts from the same markdown and the same first pandoc pass. After that they split in
two, because they want different things:

- **Targets that keep the look** (HTML, PDF, PNG, email, and later Teams/Word paste) keep the
  rendered HTML and its *final computed styles*. `email.mjs` reads them in headless Chrome and writes
  them inline.
- **Targets that rebuild the content** (Confluence, Jira, docx) throw styling away and want their own
  building blocks: a *code macro*, an *info panel*, a *status lozenge*. These must start from the
  **document structure** (pandoc's tree), not from the HTML. Confluence strips inline styles, so
  `email.mjs`'s approach would be wasted work there.

```mermaid
flowchart LR
  md[note.md] --> doc[document.lua<br/>front matter, callouts,<br/>labels, csv tables]
  doc --> r[render.lua<br/>dot / d2 / mermaid / math → SVG]
  r --> html[note.html]
  html --> pdf[weasyprint → .pdf / .png]
  html --> email[email.mjs → .email.html / .eml]
  doc --> conf[confluence.lua<br/>→ mark-flavoured .md + PNGs]
  conf --> mark[mark → Confluence page]
```

What the 2026-12 CSS work already did to make this branch easier:

- **Callout titles and code-block languages are real elements now** (`.callout-title`,
  `.code-label`, written by `document.lua`), no longer CSS `::before` text. So the pandoc tree a
  Confluence filter sees *has* the text "Decision" and "sql", and can map it to a panel title and a
  code-macro language parameter.
- **Tints are solid hex** per theme, so any colour we choose to carry over (panel backgrounds) needs
  no alpha blending.
- **Icons are decoration only** (`::before`), so nothing junk reaches Confluence.

## Three ways to get a page into Confluence

| Route | Needs | Fidelity | Verdict |
|---|---|---|---|
| **A. Paste** rendered HTML into the editor | nothing | low: code blocks mostly survive; panels, colours, diagrams (data: images), code languages don't | stopgap with no token; add later as `mdc` without publish |
| **B. `mark`** (Go CLI) compiles to storage format and publishes | `brew install kovetskiy/mark/mark`, API token | high: code macro + languages, alerts → panels, task lists, Mermaid/D2/math as attachments, page tracking | **recommended** |
| **C. Our own writer**: pandoc Lua writer → storage XHTML → REST | API token, ~400 lines Lua + attachment upload | high, but we maintain every Confluence quirk ourselves | only if `mark` can't be installed at work |

Why `mark` (checked 2026-12-02): v17.4.0 released 2026-11-26, pushed 2026-11-30, ~1.6k stars.
Its recent releases fix exactly the traps we'd otherwise hit:

- mapping code-block language aliases to Confluence's names
- task lists, same-page and cross-page anchors, footnotes as anchors
- admonition colours (v17 changed which marker is blue, yellow or red)
- definition lists published as tables, and Mermaid published as SVG with its source inside
- Cloud v2 API with scoped tokens, while Data Center stays on v1
- `--compile-only`, `--dry-run`, `--changes-only`, and `mark check`, which reports the platform and permissions

`md2cf` (Python) last saw a push in 2024-05, so it's not a good base.

## Finding out what *this* Confluence can do

Markdown flavours differ, and so do Confluence instances: Cloud or Data Center, which macros are
installed (Mermaid, draw.io, LaTeX apps), and which code languages exist. Ask the instance rather
than guess:

1. **Which platform, and what may I do:** `mark check` prints `platform: Confluence Cloud` (or Data
   Center), and whether the space allows creating pages and uploading attachments.
   - Cloud URLs: `https://<site>.atlassian.net/wiki`, auth is your email + an API token (or a scoped token).
   - Data Center: `https://confluence.<corp>/`, auth is a Personal Access Token (Bearer).
2. **Which macros render:** ask the server to render a test body without publishing anything, using
   the *convert content body* endpoint.
   - Cloud: `POST /wiki/rest/api/contentbody/convert/view`, or the newer async
     `POST /wiki/rest/api/contentbody/convert/async/view`.
   - Data Center: `POST /rest/api/contentbody/convert/view`.

   Send one small storage-format snippet per feature. An uninstalled macro comes back as an error box
   ("Unknown macro"), which we detect by its text:

   ```xml
   <ac:structured-macro ac:name="mermaid-cloud"/>   <!-- Mermaid app? (macro name per app) -->
   <ac:structured-macro ac:name="code"><ac:parameter ac:name="language">sql</ac:parameter>
     <ac:plain-text-body><![CDATA[select 1]]></ac:plain-text-body></ac:structured-macro>
   <ac:structured-macro ac:name="status"><ac:parameter ac:name="colour">Green</ac:parameter>
     <ac:parameter ac:name="title">ok</ac:parameter></ac:structured-macro>
   ```

3. **Cache the answers** per machine in `~/external/confluence.toml`, never in the dotfiles. It holds
   the base URL, space, parent page, platform, and macros found. The converter reads it. For example,
   if the Mermaid app exists, emit its macro; otherwise attach a PNG.

This is the same idea as the email path's caniemail lint: **check against the target's real
capabilities, warn on what it can't show**, instead of discovering it after publishing.

## Feature mapping

How each of our markdown features should land. "mark" means `mark` handles it once the markdown is in
a shape it reads; "filter" means `confluence.lua` has to rewrite it first.

| Our markdown | Confluence storage format | Who | Notes |
|---|---|---|---|
| headings, emphasis, links, lists, quotes | native XHTML | mark | `--title-from-h1` / `--drop-h1` for the page title |
| ```` ```sql ```` code fences | `code` macro + `language` | mark | alias map built in; an unknown language falls back to plain |
| `` `inline` `` | `<code>` | mark | |
| tables | native table | mark | no cell colours; our bold row-label column is lost |
| `> [!NOTE]` / TIP / IMPORTANT / WARNING / CAUTION | `info` / `tip` / `note` / `warning` panels | mark | Confluence naming trap: **`note` is yellow, `warning` is red** |
| `::: decision` … (our callouts) | `panel` macro, title from `.callout-title` | filter | or rewrite to an alert marker `mark` knows; the title text now exists in the tree |
| `- [ ]` / `- [x]` | `ac:task-list` | mark | |
| ```` ```mermaid ```` | PNG/SVG attachment, or the Mermaid app's macro | mark | probe for the app first (step 2 above) |
| ```` ```d2 ```` | attachment | mark | |
| ```` ```dot ```` / graphviz | attachment | filter | `render.lua` already makes SVG; write it out as a file and link it as an image |
| `$math$` | attachment (`--features=math`) | mark | or a LaTeX app macro if installed |
| ```` ```csv ```` / tsv | native table | filter | `document.lua` already turns it into a table; emit it as a gfm table |
| `<span class="badge ok">` | `status` macro (Green/Yellow/Red/Blue/Grey) | filter | ok→Green, warn→Yellow, bad→Red, info→Blue, muted→Grey |
| `toc:` front matter | `toc` macro | filter | |
| `<details>` | `expand` macro | mark | |
| footnotes | anchors | mark | |
| `title:` front matter | page title | filter | add `space:`, `parent:`, `labels:` keys; `mark` reads YAML front matter too |
| `theme:`, `footer:`, `paper:`, `numbered:`, page breaks | dropped | filter | Confluence owns the look; warn so nothing is silently lost |
| raw HTML | usually stripped (the HTML macro is off by default) | filter | convert or drop, with a warning |

## Building it

1. `brew install kovetskiy/mark/mark`. Add it to `./setup.sh check` and the interactive questions,
   next to the Markdown tools section, plus a check that `~/external/confluence.toml` exists.
   CLAUDE.md rule: no new setup scripts.
2. `markdown_generator/confluence.lua`: a pandoc filter run *after* `document.lua`, writing
   `-t gfm+yaml_metadata_block`. It handles the rows marked "filter" above, and writes diagram files
   next to the output.
3. `EXTERNAL_BUILD_CONFLUENCE` in `bash/external.sh`: pandoc with `document.lua` + `confluence.lua`,
   then `mark --compile-only` (always), then `mark --dry-run` or a publish when `MDGEN_PUBLISH=1`.
   Like `EXTERNAL_BUILD_EMAIL`, it leaves the existing mdo build untouched.
4. `<leader>mdc` in `nvim/after/plugin/core.lua` → `db_functions.markdown_confluence()`. It shows
   `mark`'s report as a notification, with warnings as WARN.
5. The probe from "Finding out what this Confluence can do" as a `mark`-adjacent step that writes
   `~/external/confluence.toml`, run once from the interactive `./setup.sh`.

## Testing

- **No Confluence needed:** `mark --compile-only note.confluence.md`, then check the storage XHTML
  is well-formed (`xmllint --noout`) and has the macros we expect (a `code` macro with
  `language=sql`, `ac:task-list`, panels). Run it over `doc/Markdown_Examples.md`, which uses every
  feature.
- **With a token, read-only:** `mark check`, the macro probe, and `mark --dry-run --changes-only`.
- **Publish:** to a page under your personal space first (`parent:` a "sandbox" page). Then
  screenshot it in Chrome next to `<leader>mdo`'s HTML to compare.

## Safety

- Publishing is visible to colleagues and gets indexed, so the default is dry-run. `MDGEN_PUBLISH=1` is explicit.
- Tokens: macOS Keychain (`security find-generic-password -s confluence -w`) or
  `~/external/confluence.toml`, never in the dotfiles. `mark` reads `-p -` from stdin.
- Work page content stays out of this repo, same rule as the home server's `~/external/` split.

## Open questions for the work computer

- Cloud (`*.atlassian.net`) or Data Center? This changes the URLs, auth, and v1 vs v2 API.
- Can you `brew install` there? If not, route C (our own writer), or `mark`'s Docker image.
- Is a Mermaid or draw.io app installed? The probe answers it.
- Does the company allow personal API tokens, or only scoped ones? `mark`'s README lists the scopes
  it needs for v2.

## Sources

- `mark`: [README](https://github.com/kovetskiy/mark) · [releases](https://github.com/kovetskiy/mark/releases)
- `md2cf`: [repo](https://github.com/iamjackg/md2cf)
- Convert content body: [Cloud v1 API](https://developer.atlassian.com/cloud/confluence/rest/v1/api-group-content-body/) ·
  [Data Center API](https://developer.atlassian.com/server/confluence/rest/v1000/api-group-content-body) ·
  [when convert fails](https://community.developer.atlassian.com/t/using-convert-storage-to-view-api-and-understanding-when-it-fails-to-convert/45019) ·
  [CONFCLOUD-79781](https://jira.atlassian.com/browse/CONFCLOUD-79781) (`expand=body.view` deprecation)
- Atlassian MCP: its `createConfluencePage` may accept `contentFormat: markdown`
  ([third-party schema listing](https://docs.composio.dev/toolkits/atlassian_mcp.md)), but this isn't
  confirmed against Atlassian's docs, and a [404 report](https://community.developer.atlassian.com/t/confluence-page-creation-via-atlassian-mcp-rovo-returns-404-but-rest-works-fine-anyone-else-seeing-this/99291)
  exists. That route would be "markdown in, Atlassian's own conversion out": less control than `mark`.
