---@diagnostic disable: undefined-global
-- confluence.lua — pandoc Lua filter: our markdown → Confluence storage-format macros.
-- Runs AFTER document.lua and render.lua in `mdgen.py confluence`; mdgen.py then turns
-- images / inline SVG into attachments, takes the first H1 as the page title and checks
-- the result is well-formed XML.
--
--   ```lang          → code macro (language mapped to Confluence's names, else plain)
--   > [!NOTE] …      → info / tip / note / warning panel (NOTE→info, TIP→tip,
--                      IMPORTANT→info, WARNING→note (yellow), CAUTION→warning (red))
--   ::: decision …   → the same panels, titled by the callout ("Decision", or {title=…})
--   - [ ] / - [x]    → task list
--   toc: front matter → toc macro
--   <span class="badge ok">Shipped</span> → status lozenge (ok/warn/bad/info/muted/accent)
--   <details><summary>T</summary> … </details> (blank lines inside) → expand macro
--   definition lists → two-column table
--   theme marker, page breaks → dropped (Confluence owns the look)

local stringify = pandoc.utils.stringify

-- Confluence code-block languages (Cloud editor names); anything else is plain text
local LANG = {}
for l in ([[bash c clojure cpp csharp css dart diff elixir erlang go graphql groovy haskell html
  java javascript json jsx kotlin lua matlab objectivec perl php powershell python r ruby rust
  sass scala shell sql swift tsx typescript xml yaml]]):gmatch('%S+') do LANG[l] = l end
for k, v in pairs({ sh = 'bash', zsh = 'bash', console = 'bash', terminal = 'bash', shellsession = 'bash',
  py = 'python', js = 'javascript', ts = 'typescript', yml = 'yaml', rb = 'ruby', rs = 'rust',
  cs = 'csharp', ['c#'] = 'csharp', ['c++'] = 'cpp', kt = 'kotlin', golang = 'go', jsonc = 'json',
  patch = 'diff', ps1 = 'powershell', htm = 'html', svg = 'xml' }) do LANG[k] = v end

local ALERT = { note = 'info', tip = 'tip', important = 'info', warning = 'note', caution = 'warning' }
local CALLOUT = { summary = 'info', tldr = 'info', decision = 'info', risk = 'note', breaking = 'warning',
                  deprecated = 'note', action = 'tip', example = 'info', question = 'info',
                  rollback = 'warning', perf = 'tip' }
local BADGE = { ok = 'Green', warn = 'Yellow', bad = 'Red', info = 'Blue', muted = 'Grey', accent = 'Purple' }

local function esc(s)
  return (s:gsub('&', '&amp;'):gsub('<', '&lt;'):gsub('>', '&gt;'):gsub('"', '&quot;'))
end

local function has_class(el, cls)
  for _, c in ipairs(el.classes or {}) do if c == cls then return true end end
  return false
end

local function param(name, value)
  return '<ac:parameter ac:name="' .. name .. '">' .. esc(value) .. '</ac:parameter>'
end

-- ── code ────────────────────────────────────────────────────────────────────
function CodeBlock(el)
  local lang = LANG[(el.classes[1] or ''):lower()]
  -- CDATA can't contain "]]>": split it across two sections
  local body = el.text:gsub(']]>', ']]]]><![CDATA[>')
  return pandoc.RawBlock('html', '<ac:structured-macro ac:name="code">'
    .. (lang and param('language', lang) or '')
    .. '<ac:plain-text-body><![CDATA[' .. body .. ']]></ac:plain-text-body></ac:structured-macro>')
end

-- ── panels, task lists, code wrappers ──────────────────────────────────────
local function panel(macro, title, blocks)
  return { pandoc.RawBlock('html', '<ac:structured-macro ac:name="' .. macro .. '">'
             .. (title ~= '' and param('title', title) or '') .. '<ac:rich-text-body>'),
           table.unpack(blocks), pandoc.RawBlock('html', '</ac:rich-text-body></ac:structured-macro>') }
end

-- wrappers as raw blocks around the item's own blocks (not a separate pandoc.write:
-- that would render a footnote inside the task instead of at the page end)
local function task_list(el)
  local out = { pandoc.RawBlock('html', '<ac:task-list>') }
  for _, item in ipairs(el.content[1].content) do
    local first, done = item[1], false
    if first and first.content and first.content[1] and first.content[1].t == 'RawInline' then
      done = first.content[1].text:find('done') ~= nil
      first.content:remove(1)
    end
    out[#out + 1] = pandoc.RawBlock('html', '<ac:task><ac:task-status>' .. (done and 'complete' or 'incomplete')
      .. '</ac:task-status><ac:task-body>')
    for _, b in ipairs(item) do out[#out + 1] = (b.t == 'Para') and pandoc.Plain(b.content) or b end
    out[#out + 1] = pandoc.RawBlock('html', '</ac:task-body></ac:task>')
  end
  out[#out + 1] = pandoc.RawBlock('html', '</ac:task-list>')
  return out
end

function Div(el)
  if has_class(el, 'code-label') then return {} end       -- the language is in the macro
  if has_class(el, 'code') then return el.content end     -- unwrap: the code macro is inside
  if has_class(el, 'task-list') and el.content[1] and el.content[1].t == 'BulletList' then
    return task_list(el)
  end
  for _, c in ipairs(el.classes) do
    local first = el.content[1]
    if ALERT[c] and first and has_class(first, 'title') then
      return panel(ALERT[c], stringify(first), { table.unpack(el.content, 2) })
    end
    if CALLOUT[c] and first and has_class(first, 'callout-title') then
      return panel(CALLOUT[c], stringify(first), { table.unpack(el.content, 2) })
    end
  end
end

-- ── definition list → two-column table (Confluence has no <dl>) ─────────────
function DefinitionList(el)
  local rows = {}
  for _, item in ipairs(el.content) do
    local body = {}
    for _, def in ipairs(item[2]) do for _, b in ipairs(def) do body[#body + 1] = b end end
    rows[#rows + 1] = { { pandoc.Plain(item[1]) }, body }
  end
  return pandoc.utils.from_simple_table(
    pandoc.SimpleTable({}, { 'AlignDefault', 'AlignDefault' }, { 0, 0 }, {}, rows))
end

-- ── badges → status lozenges ────────────────────────────────────────────────
function Inlines(inlines)
  local out, i = pandoc.Inlines({}), 1
  while i <= #inlines do
    local el = inlines[i]
    local kind = el.t == 'RawInline' and el.format == 'html' and el.text:match('^<span class="badge (%w+)">$')
    local close
    if kind then
      for j = i + 1, #inlines do
        if inlines[j].t == 'RawInline' and inlines[j].text == '</span>' then close = j break end
      end
    end
    if close then
      local label = stringify(pandoc.Inlines({ table.unpack(inlines, i + 1, close - 1) }))
      out:insert(pandoc.RawInline('html', '<ac:structured-macro ac:name="status">'
        .. param('colour', BADGE[kind] or 'Grey') .. param('title', label) .. '</ac:structured-macro>'))
      i = close + 1
    else
      out:insert(el)
      i = i + 1
    end
  end
  return out
end

-- ── block-level raw HTML: TOC, theme marker, page breaks, <details> ─────────
function Blocks(blocks)
  local out, skip = pandoc.Blocks({}), false
  for _, b in ipairs(blocks) do
    local t = b.t == 'RawBlock' and b.format == 'html' and b.text or nil
    if skip then
      if t and t:match('^%s*</nav>') then skip = false end
    elseif t and t:match('^<nav id="TOC"') then
      out:insert(pandoc.RawBlock('html', '<ac:structured-macro ac:name="toc" />'))
      skip = not t:match('</nav>%s*$')
    elseif t and (t:match('^<div%s+class="doc[%s"]') or t:match('class="pagebreak"')) then
      -- dropped: Confluence owns page look and paging
    elseif t and t:match('^%s*<details') and not t:match('</details>') then
      local title = t:match('<summary>(.-)</summary>') or ''
      out:insert(pandoc.RawBlock('html', '<ac:structured-macro ac:name="expand">'
        .. (title ~= '' and param('title', title:gsub('<[^>]+>', '')) or '') .. '<ac:rich-text-body>'))
    elseif t and t:match('^%s*</details>%s*$') then
      out:insert(pandoc.RawBlock('html', '</ac:rich-text-body></ac:structured-macro>'))
    else
      out:insert(b)
    end
  end
  return out
end

-- Blocks runs last so the TOC / details scan sees the panels and macros above
return {
  { CodeBlock = CodeBlock },
  { Div = Div, DefinitionList = DefinitionList, Inlines = Inlines },
  { Blocks = Blocks },
}
