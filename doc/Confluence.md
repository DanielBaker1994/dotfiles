---
title: Markdown → Confluence
subtitle: Built 2026-12-02 · work = Confluence Cloud, token-only auth · publishing is the Confluence skill's job
toc: 2
---

::: tldr
`<leader>mdc` (or `mdgen confluence note.md`) turns our markdown into **Confluence storage
format**: `note.confluence.html`, plus `note.confluence/` with the attachments (diagrams, images)
and `note.confluence.json` (page title + attachment list). The **Confluence skill on the work
computer publishes it**: body = the `.html`, attachments = the folder. Nothing here talks to
Confluence. The output is checked by `./setup.sh test` (well-formed XML, the expected macros,
attachments present).
:::

## Commands

```bash
<leader>mdc                          # nvim: write note.confluence.html + note.confluence/ + note.confluence.json
mdgen confluence note.md [OUT]       # same from the shell (EXTERNAL_BUILD_CONFLUENCE note.md also works)
./setup.sh test                      # regression check, Confluence output included
```

Handing it to the skill: create or update the page titled `title` from the `.json`, with body
`note.confluence.html` (representation `storage`), and upload every file listed in `attachments`
from `note.confluence/` to that page. The body references attachments by file name
(`<ri:attachment ri:filename="diagram-1.svg"/>`), so upload them under the same names.

All markdown targets, one tool (`markdown_generator/mdgen.py`):

| Key | Command | Output |
|---|---|---|
| `<leader>mdo` / `mdp` | `mdgen build` | `.html` `.pdf` `.png` |
| `<leader>mdw` | `mdgen build --html-only` on every `:w` | `.html` |
| `<leader>mde` | `mdgen email` | `.email.html` `.eml` + clipboard (Outlook) |
| `<leader>mdc` | `mdgen confluence` | `.confluence.html` + `.confluence/` + `.json` |

## How it fits into the markdown pipeline

Every target starts from the same markdown and the same first pandoc pass. After that they split in
two:

- **Targets that keep the look** (HTML, PDF, PNG, email) keep the rendered HTML and its *final
  computed styles*. `email.mjs` reads them in headless Chrome and writes them inline.
- **Targets that rebuild the content** (Confluence; later Jira, docx) throw styling away and use
  their own building blocks: a *code macro*, an *info panel*, a *status lozenge*. They start from
  pandoc's **document structure**: `confluence.lua` runs inside pandoc, after `document.lua` and
  `render.lua`.

```mermaid
flowchart LR
  md[note.md] --> doc[document.lua<br/>front matter, callouts,<br/>labels, csv tables]
  doc --> r[render.lua<br/>dot / d2 / mermaid / math → SVG]
  r --> html[note.html]
  html --> pdf[weasyprint → .pdf / .png]
  html --> email[email.mjs → .email.html<br/>mdgen.py → .eml]
  r --> conf[confluence.lua<br/>code / panels / tasks / toc / status]
  conf --> st[mdgen.py → storage XHTML<br/>+ attachments + .json]
  st --> skill[Confluence skill → page]
```

What makes this branch work:

- **Callout titles and code languages are real elements** (`.callout-title`, `.code-label`, from
  `document.lua`), not CSS `::before` text, so `confluence.lua` can read "Decision" and "sql".
- **`render.lua` knows the target** (`-M mdgen-target=confluence`): a dark theme's diagrams are
  drawn in the light palette, since the page is white.
- **`mdgen.py` (Python, not bash)** does the parts pandoc can't: images and inline SVG → attachment
  files, page title out of the body, named entities → numeric (storage format is XML), an XML
  well-formedness check, and a warning for every tag Confluence would drop.

## Feature mapping (all done)

| Our markdown | Storage format | Notes |
|---|---|---|
| headings, emphasis, links, lists, quotes, tables | native XHTML | no cell colours; the first H1 becomes the page title |
| ```` ```sql ```` code fences | `code` macro + `language` | aliases (py, js, sh, yml…) → Confluence names; unknown → plain; `]]>` in code is split across CDATA |
| `> [!NOTE]` TIP IMPORTANT WARNING CAUTION | `info` `tip` `info` `note` `warning` panels | Confluence naming trap: **`note` is yellow, `warning` is red** |
| `::: decision` … (our callouts) | the same panels, titled | risk/deprecated → note, breaking/rollback → warning, action/perf → tip, rest → info |
| `- [ ]` / `- [x]` | `ac:task-list` | footnotes inside tasks still land at the page end |
| ```` ```mermaid ```` ```` ```dot ```` `$math$` | `.svg` attachment + `ac:image` | inline SVG pulled out by `mdgen.py`; width carried over |
| ```` ```d2 ```` and mermaid PNG fallbacks | `.svg` / `.png` attachment | from their `data:` images |
| local images | attachment (copied) | found next to the note, then in `$ASSET_PICTURES_DIRECTORY_GLOBAL` |
| remote images | `ri:url` | |
| ```` ```csv ```` / tsv | native table | `document.lua` already makes it a table |
| `<span class="badge ok">` | `status` lozenge | ok Green, warn Yellow, bad Red, info Blue, muted Grey, accent Purple |
| `toc:` front matter | `toc` macro | |
| `<details><summary>T</summary>` (blank lines inside) | `expand` macro, titled | |
| definition lists | two-column table | Confluence has no `<dl>` |
| footnotes | anchors + list at the end | |
| `theme:`, `footer:`, page breaks | dropped | Confluence owns the look |
| other raw HTML | passed through, **with a warning** | e.g. `<kbd>`: Confluence drops or escapes it |

## Testing

`./setup.sh test` (= `mdgen.py test`) converts `markdown_generator/tests/confluence.md` (every
feature above, on a dark theme) and `doc/Markdown_Examples.md`. It checks:

- the XML is well-formed
- each macro is there: code + language, the `]]>` split, panels, the titled callout, task list,
  toc, status, expand, `ri:url`
- footnotes land after the task list
- the dark-theme diagram is drawn light
- every referenced attachment was written

It does not check how Confluence renders the page; that's the skill's first publish. Publish to a
sandbox page first, then compare it with `<leader>mdo`'s HTML.

## Reference for the skill: work auth (Cloud, token, no email) {#work-auth}

The skill already handles this. Kept in case it ever needs debugging.

| Credential | Header | URL |
|---|---|---|
| personal API token | Basic `email:token` | `https://<site>.atlassian.net/wiki/...` |
| **scoped / service-account token** (ours: no email) | **`Authorization: Bearer <token>`** | **`https://api.atlassian.com/ex/confluence/<cloudId>/wiki/...`** |

A token-only credential works **only through the `api.atlassian.com` gateway**. Sending it to the
`atlassian.net` URL gives a 401. Read-only smoke test:

```bash
curl -s https://<site>.atlassian.net/_edge/tenant_info        # → {"cloudId":"…"}  (NOT the organization id)
curl -s -H "Authorization: Bearer $TOKEN" -H "Accept: application/json" \
  "https://api.atlassian.com/ex/confluence/<cloudId>/wiki/api/v2/spaces?limit=1"
```

- **200**: works.
- **401**: the token wants Basic auth with its service-account email, or the cloudId is wrong.
- **403**: a scope is missing. Storage-format bodies, attachments and the v1 convert endpoint need
  the classic `read:confluence-content.all` / `write:confluence-content` alongside the granular
  page scopes.

## Ideas not built (yet)

- **Macro probe:** ask the instance which macros render (for example a Mermaid app), via
  `POST …/wiki/rest/api/contentbody/convert/view` with a test snippet. An uninstalled macro comes
  back as an "Unknown macro" box. That would let `confluence.lua` emit the app's macro instead of an
  SVG. Cache the answers in `~/external/confluence.toml`, never in the dotfiles.
- **`kovetskiy/mark`:** a Go CLI that also publishes (checked 2026-12-02: v17.4.0, active). We
  generate storage format ourselves and the skill publishes, so it isn't needed. Its release notes
  were the checklist for the traps handled above: language aliases, admonition colours,
  deflist → table, footnote anchors.

## Sources

- `mark`: [README](https://github.com/kovetskiy/mark) · [releases](https://github.com/kovetskiy/mark/releases)
- Token-only auth: [service-account API tokens (Bearer via api.atlassian.com)](https://support.atlassian.com/user-management/docs/manage-api-tokens-for-service-accounts/) ·
  [401 for service accounts](https://support.atlassian.com/atlassian-cloud/kb/401-unauthorized-error-when-service-account-accesses-jira-or-confluence-api/) ·
  [making calls via the gateway](https://developer.atlassian.com/cloud/oauth/getting-started/making-calls-to-api/)
- Convert content body: [Cloud v1 API](https://developer.atlassian.com/cloud/confluence/rest/v1/api-group-content-body/) ·
  [CONFCLOUD-79781](https://jira.atlassian.com/browse/CONFCLOUD-79781)
