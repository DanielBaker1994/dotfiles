---@diagnostic disable: undefined-global
-- document.lua — pandoc Lua filter: document-level conveniences. Runs BEFORE
-- render.lua in mdgen.py (build / email / confluence).
--
-- Front matter (all optional) — the same switches as the marker line, but in
-- the YAML block AI tools already write:
--
--   ---
--   title: Q3 Platform Review      # becomes the `# Title` if the body has none
--   subtitle: Prepared for …       # (else author · date) → the subtitle line
--   theme: tokyo-night             # = <div class="doc tokyo-night"> (any CSS palette)
--   footer: Confidential           # PDF footer, left (implies the doc template)
--   clean: true                    # copy-friendly PDF: no icon-font glyphs
--   toc: true                      # contents after the title (or a depth: 2, 3)
--   numbered: true                 # 1 / 1.1 / 1.1.1 heading numbers (TOC too)
--   paper: a4                      # any CSS page size: letter, a4, "a4 landscape"
--   ---
--
-- Markdown niceties:
--   ```lang          every code block gets a small "icon + language" label
--   - [ ] / - [x]    task lists drawn as boxes (weasyprint can't draw checkboxes)
--   ::: risk         fenced-div callouts (= <div class="callout risk">), and
--   ::: warning      alerts (= > [!WARNING]); {title="…"} renames either
--   ```csv / ```tsv  → a real table (first row = header)
--   ```svg           → the SVG itself, inline
--   \newpage, \pagebreak, <!-- pagebreak -->, ::: pagebreak  → page break
--   ![](~/pics/x.png)  ~/ and $HOME/ image paths expand (as in nvim's image.nvim)
--   tables whose first column is all numbers lose the bold "row label" column

local ALERTS = { note = 'Note', tip = 'Tip', important = 'Important', warning = 'Warning', caution = 'Caution' }
-- callout kind → title, emitted as a real <div class="callout-title"> (not CSS ::before
-- content) so email, Confluence, docx, plain text and copy/paste all keep it
local CALLOUTS = { decision = 'Decision', risk = 'Risk', breaking = 'Breaking change',
                   deprecated = 'Deprecated', action = 'Action', example = 'Example',
                   question = 'Open question', rollback = 'Rollback', perf = 'Performance',
                   summary = 'Summary', tldr = 'TL;DR' }
-- fences another filter (render.lua) or this one turns into something else
local RENDERED = { mermaid = 1, dot = 1, graphviz = 1, d2 = 1, csv = 1, tsv = 1, svg = 1 }
local NO_LABEL = { text = 1, txt = 1, plain = 1, plaintext = 1, none = 1, output = 1 }
local ALIAS = { js = 'javascript', ts = 'typescript', py = 'python', yml = 'yaml', rb = 'ruby',
                rs = 'rust', cs = 'csharp', ['c++'] = 'cpp', kt = 'kotlin', md = 'markdown',
                ps1 = 'powershell', docker = 'dockerfile', make = 'makefile', tf = 'hcl',
                terraform = 'hcl', golang = 'go', jsonc = 'json', patch = 'diff', tex = 'latex',
                terminal = 'console', shellsession = 'console' }
-- Nerd Font glyphs, the same ones nvim-web-devicons (render-markdown) shows
local ICON = {
  bash = '\u{e795}', c = '\u{e61e}', cmake = '\u{e794}', console = '\u{e795}', cpp = '\u{e61d}',
  csharp = '\u{f031b}', css = '\u{e6b8}', dart = '\u{e798}', diff = '\u{e728}',
  dockerfile = '\u{f0868}', elixir = '\u{e62d}', go = '\u{e627}', graphql = '\u{f20e}',
  haskell = '\u{e61f}', hcl = '\u{e69a}', html = '\u{e736}', ini = '\u{e615}', java = '\u{e738}',
  javascript = '\u{e60c}', json = '\u{e60b}', jsx = '\u{e625}', kotlin = '\u{e634}',
  latex = '\u{e69b}', log = '\u{f0331}', lua = '\u{e620}', makefile = '\u{e779}',
  markdown = '\u{f48a}', nix = '\u{f313}', perl = '\u{e769}', php = '\u{e608}',
  powershell = '\u{f0a0a}', python = '\u{e606}', r = '\u{f07d4}', ruby = '\u{e791}', rust = '\u{e68b}',
  scala = '\u{e737}', sh = '\u{e795}', shell = '\u{e795}', sql = '\u{e706}', swift = '\u{e755}',
  toml = '\u{e6b2}', tsx = '\u{e7ba}', typescript = '\u{e628}', vim = '\u{e62b}', xml = '\u{f05c0}',
  yaml = '\u{e8eb}', zig = '\u{e6a9}', zsh = '\u{e795}',
}

local stringify = pandoc.utils.stringify

local function has_class(el, cls)
  for _, c in ipairs(el.classes) do if c == cls then return true end end
  return false
end

local function truthy(v)
  if v == nil then return false end
  if type(v) == 'boolean' then return v end
  local s = stringify(v):lower()
  return s ~= '' and s ~= 'false' and s ~= 'no' and s ~= '0'
end

local function attr_escape(s)
  return (s:gsub('&', '&amp;'):gsub('"', '&quot;'):gsub('<', '&lt;'))
end

local PAGEBREAK = pandoc.RawBlock('html', '<div class="pagebreak"></div>')

-- ── tables: no bold "label" column when the first column is all numbers ────
local function label_table(tbl)
  local rows, numeric = 0, true
  for _, body in ipairs(tbl.bodies) do
    for _, row in ipairs(body.body) do
      local cell = row.cells[1]
      local s = cell and stringify(cell.contents) or ''
      rows = rows + 1
      if s ~= '' and not s:match('^[%s%d%.,%%%$%-+~<>=]+$') then numeric = false end
    end
  end
  if rows > 0 and numeric then tbl.classes:insert('no-label') end
  return tbl
end

-- ── code blocks: label, csv/tsv tables, inline svg ─────────────────────────
local function code_block(el)
  local raw = el.classes[1]
  if not raw then return nil end
  local lang = raw:lower()
  if lang == 'csv' or lang == 'tsv' then
    local ok, parsed = pcall(pandoc.read, el.text, lang)
    if ok and parsed.blocks[1] and parsed.blocks[1].t == 'Table' then
      return label_table(parsed.blocks[1])
    end
    pandoc.log.warn(lang .. ' block could not be parsed as a table; left as code')
    return nil
  end
  if lang == 'svg' then
    return pandoc.RawBlock('html', '<figure class="diagram svg">' .. el.text .. '</figure>')
  end
  if RENDERED[lang] or NO_LABEL[lang] then return nil end
  local name = ALIAS[lang] or lang
  -- label text is real (copy/email/Confluence keep it); the icon is decoration in ::before
  local label = pandoc.Div({ pandoc.Plain({ pandoc.Str(name) }) }, pandoc.Attr('', { 'code-label' },
    { ['data-icon'] = ICON[name] and (ICON[name] .. '  ') or '' }))
  return pandoc.Div({ label, el }, pandoc.Attr('', { 'code' }, { ['data-lang'] = name }))
end

-- ── task lists: ☐ / ☒ (pandoc's gfm reader) → drawn boxes ──────────────────
local function task_marker(item)
  local first = item[1]
  if not first or (first.t ~= 'Plain' and first.t ~= 'Para') then return nil end
  local s = first.content[1]
  if s and s.t == 'Str' and (s.text == '☐' or s.text == '☒') then return first, s.text == '☒' end
  return nil
end

local function bullet_list(el)
  for _, item in ipairs(el.content) do
    if not task_marker(item) then return nil end
  end
  for _, item in ipairs(el.content) do
    local first, done = task_marker(item)
    if not first then return nil end
    first.content:remove(1)
    if first.content[1] and first.content[1].t == 'Space' then first.content:remove(1) end
    first.content:insert(1, pandoc.RawInline('html',
      '<span class="task-box' .. (done and ' done' or '') .. '" aria-hidden="true"></span>'))
  end
  return pandoc.Div({ el }, pandoc.Attr('', { 'task-list' }))
end

local function html_escape(s)
  return (s:gsub('&', '&amp;'):gsub('<', '&lt;'):gsub('>', '&gt;'):gsub('"', '&quot;'))
end

-- Parse a bullet list inside ::: progress or ::: chart into clean data-driven HTML
local function parse_metric_rows(el)
  local list
  for _, b in ipairs(el.content) do
    if b.t == 'BulletList' then list = b break end
  end
  if not list then return nil end
  local rows = {}
  for _, item in ipairs(list.content) do
    local line = stringify(item):gsub('^%s+', ''):gsub('%s+$', '')
    local label, val = line:match('^(.-)%s*:%s*(.+)$')
    if label and val and label ~= '' then
      rows[#rows + 1] = { label = label, val = val }
    end
  end
  return #rows > 0 and rows or nil
end

local function parse_number(s)
  local clean = s:gsub(',', '')
  local num, suf = clean:match('([%d%.]+)%s*([kKmMbB]?)')
  if not num then return nil end
  local n = tonumber(num)
  if not n then return nil end
  local mult = ({ k = 1e3, K = 1e3, m = 1e6, M = 1e6, b = 1e9, B = 1e9 })[suf] or 1
  return n * mult
end

local function build_progress(el)
  local rows = parse_metric_rows(el)
  if not rows then return nil end
  local variant = ''
  for _, c in ipairs(el.classes) do
    if c == 'ok' or c == 'warn' or c == 'bad' or c == 'info' then variant = ' ' .. c break end
  end
  local out = { '<div class="progress' .. variant .. '">' }
  for _, r in ipairs(rows) do
    local a, b = r.val:match('([%d%.]+)%s*/%s*([%d%.]+)')
    local pct
    if a and b and tonumber(b) and tonumber(b) > 0 then
      pct = math.floor(tonumber(a) / tonumber(b) * 100 + 0.5)
    else
      local n = tonumber((r.val:gsub(',', ''):match('([%d%.]+)')))
      pct = n and math.floor(n + 0.5) or 0
    end
    pct = math.max(0, math.min(100, pct))
    local lbl, val = html_escape(r.label), html_escape(r.val)
    out[#out + 1] = string.format(
      '<div class="progress-row" data-pct="%d" data-label="%s" data-val="%s">' ..
      '<div class="progress-head"><span class="progress-label">%s</span><span class="progress-val">%s</span></div>' ..
      '<div class="progress-track"><div class="progress-fill" style="width:%d%%"></div></div></div>',
      pct, lbl, val, lbl, val, pct)
  end
  out[#out + 1] = '</div>'
  return pandoc.RawBlock('html', table.concat(out))
end

local function build_chart(el)
  local rows = parse_metric_rows(el)
  if not rows then return nil end
  local maxv = 0
  for _, r in ipairs(rows) do
    r.num = parse_number(r.val) or 0
    if r.num > maxv then maxv = r.num end
  end
  local out = { '<div class="chart">' }
  for _, r in ipairs(rows) do
    local pct = maxv > 0 and math.max(2, math.floor(r.num / maxv * 100 + 0.5)) or 0
    local lbl, val = html_escape(r.label), html_escape(r.val)
    out[#out + 1] = string.format(
      '<div class="chart-row" data-pct="%d" data-label="%s" data-val="%s">' ..
      '<span class="chart-label">%s</span>' ..
      '<span class="chart-track"><span class="chart-fill" style="width:%d%%"></span></span>' ..
      '<span class="chart-val">%s</span></div>',
      pct, lbl, val, lbl, pct, val)
  end
  out[#out + 1] = '</div>'
  return pandoc.RawBlock('html', table.concat(out))
end

local function build_steps(el)
  local lists = {}
  for _, b in ipairs(el.content) do
    if b.t == 'BulletList' then
      lists[#lists + 1] = b
    elseif b.t == 'Div' and has_class(b, 'task-list') and b.content[1] and b.content[1].t == 'BulletList' then
      lists[#lists + 1] = b.content[1]
    end
  end
  if #lists == 0 then return nil end
  local steps = {}
  for _, list in ipairs(lists) do
    for _, item in ipairs(list.content) do
      local first = item[1]
      local state, label
      if first and (first.t == 'Plain' or first.t == 'Para') and first.content[1]
          and first.content[1].t == 'RawInline' and first.content[1].format == 'html'
          and first.content[1].text:match('task%-box') then
        state = first.content[1].text:match('done') and 'done' or 'pending'
        local rest = {}
        for i = 2, #first.content do rest[#rest + 1] = first.content[i] end
        label = stringify(pandoc.Plain(rest)):gsub('^%s+', ''):gsub('%s+$', '')
      else
        local raw = stringify(item):gsub('^%s+', ''):gsub('%s+$', '')
        if raw:match('^☒%s*') then
          state, label = 'done', raw:gsub('^☒%s*', '')
        elseif raw:match('^☐%s*') then
          state, label = 'pending', raw:gsub('^☐%s*', '')
        elseif raw:match('^%[[xX]%]%s*') then
          state, label = 'done', raw:gsub('^%[[xX]%]%s*', '')
        elseif raw:match('^%[[>%*~]%]%s*') then
          state, label = 'active', raw:gsub('^%[[>%*~]%]%s*', '')
        elseif raw:match('^%[ %]%s*') then
          state, label = 'pending', raw:gsub('^%[ %]%s*', '')
        else
          state, label = 'pending', raw
        end
      end
      if label and label ~= '' then
        steps[#steps + 1] = { state = state, label = label }
      end
    end
  end
  if #steps == 0 then return nil end
  local out = { '<div class="steps">' }
  for i, st in ipairs(steps) do
    local icon = st.state == 'done' and '✓' or (st.state == 'active' and '●' or tostring(i))
    local lbl = html_escape(st.label)
    out[#out + 1] = string.format(
      '<div class="step %s" data-state="%s" data-step="%d" data-label="%s">' ..
      '<div class="step-dot">%s</div><div class="step-label">%s</div></div>',
      st.state, st.state, i, lbl, icon, lbl)
  end
  out[#out + 1] = '</div>'
  return pandoc.RawBlock('html', table.concat(out))
end

local function build_sparkline(el)
  local rows = parse_metric_rows(el)
  if not rows then return nil end
  local out = { '<div class="sparkline">' }
  local any = false
  for _, r in ipairs(rows) do
    local vals, raw_strs = {}, {}
    for tok in r.val:gmatch('[^,%s]+') do
      local n = tonumber(tok)
      if n then
        vals[#vals + 1] = n
        raw_strs[#raw_strs + 1] = tok
      end
    end
    if #vals >= 2 then
      any = true
      local minv, maxv = vals[1], vals[1]
      for _, v in ipairs(vals) do
        if v < minv then minv = v end
        if v > maxv then maxv = v end
      end
      local first, last = vals[1], vals[#vals]
      local delta = ''
      if first ~= 0 then
        local pct = math.floor((last - first) / math.abs(first) * 100 + (last >= first and 0.5 or -0.5))
        delta = (pct >= 0 and '+' or '') .. tostring(pct) .. '%'
      else
        delta = (last >= 0 and '+' or '') .. raw_strs[#raw_strs]
      end
      local trend = last > first and 'up' or (last < first and 'down' or 'flat')
      local bars = {}
      local span = maxv - minv
      for i, v in ipairs(vals) do
        local h = span > 0 and math.floor(15 + ((v - minv) / span) * 85 + 0.5) or 60
        local cls = i == #vals and 'spark-bar last' or 'spark-bar'
        bars[#bars + 1] = string.format('<span class="%s" style="height:%d%%"></span>', cls, h)
      end
      local lbl = html_escape(r.label)
      out[#out + 1] = string.format(
        '<div class="spark-row" data-label="%s" data-vals="%s" data-latest="%s" data-delta="%s" data-trend="%s">' ..
        '<span class="spark-label">%s</span>' ..
        '<span class="spark-bars">%s</span>' ..
        '<span class="spark-meta"><strong class="spark-latest">%s</strong> <span class="spark-delta %s">%s</span></span></div>',
        lbl, table.concat(raw_strs, ','), html_escape(raw_strs[#raw_strs]), html_escape(delta), trend,
        lbl, table.concat(bars), html_escape(raw_strs[#raw_strs]), trend, html_escape(delta))
    end
  end
  if not any then return nil end
  out[#out + 1] = '</div>'
  return pandoc.RawBlock('html', table.concat(out))
end

-- ── fenced divs: callouts, alerts, page breaks, progress, charts, steps, sparklines ──
local function div(el)
  if has_class(el, 'pagebreak') and #el.content == 0 then return PAGEBREAK end
  if has_class(el, 'progress') then return build_progress(el) end
  if has_class(el, 'chart') then return build_chart(el) end
  if has_class(el, 'steps') then return build_steps(el) end
  if has_class(el, 'sparkline') then return build_sparkline(el) end
  local title = el.attributes.title
  for _, c in ipairs(el.classes) do
    if ALERTS[c] then
      local f = el.content[1]
      if not (f and f.t == 'Div' and has_class(f, 'title')) then   -- not already gfm's
        el.content:insert(1, pandoc.Div({ pandoc.Para({ pandoc.Str(title or ALERTS[c]) }) },
          pandoc.Attr('', { 'title' })))
        el.attributes.title = nil
      end
      return el
    end
    if CALLOUTS[c] then
      if not has_class(el, 'callout') then el.classes:insert(1, 'callout') end
      el.attributes.title = nil
      el.content:insert(1, pandoc.Div({ pandoc.Plain({ pandoc.Str(title or CALLOUTS[c]) }) },
        pandoc.Attr('', { 'callout-title' })))
      return el
    end
  end
  return nil
end

local function para(el)
  if #el.content == 1 and el.content[1].t == 'Str' then
    local t = el.content[1].text
    if t == '\\newpage' or t == '\\pagebreak' then return PAGEBREAK end
  end
end

-- ── images: ~/ and $HOME/ paths (nvim's image.nvim expands them; pandoc
-- would look for a folder literally named "~") ─────────────────────────────
local HOME = os.getenv('HOME') or ''
local function image(el)
  local rest = el.src:match('^~(/.*)') or el.src:match('^%$HOME(/.*)') or el.src:match('^%${HOME}(/.*)')
  if rest and HOME ~= '' then
    el.src = HOME .. rest
    return el
  end
end

local function raw_block(el)
  if el.format == 'html' and el.text:match('^%s*<!%-%-%s*page%-?break%s*%-%->%s*$') then return PAGEBREAK end
end

-- ── document level: title, numbering, TOC, theme marker, paper ─────────────
local function is_marker(b)
  return b.t == 'RawBlock' and b.format == 'html' and b.text:match('<div%s+class="doc[%s"]') ~= nil
end

-- index of the first block that is real content (skips marker / style lines)
local function first_content(blocks)
  for i, b in ipairs(blocks) do
    if not (b.t == 'RawBlock' and b.format == 'html') then return i end
  end
  return nil
end

local function number_headings(blocks, from)
  local top = math.huge
  for i = from, #blocks do
    if blocks[i].t == 'Header' then top = math.min(top, blocks[i].level) end
  end
  if top == math.huge then return end
  local n = { 0, 0, 0 }
  for i = from, #blocks do
    local h = blocks[i]
    local depth = h.t == 'Header' and (h.level - top + 1) or 0
    if depth >= 1 and depth <= 3 and not has_class(h, 'unnumbered') then
      n[depth] = n[depth] + 1
      for d = depth + 1, 3 do n[d] = 0 end
      local label = table.concat({ table.unpack(n, 1, depth) }, '.')
      h.content:insert(1, pandoc.Space())
      h.content:insert(1, pandoc.Span({ pandoc.Str(label) }, pandoc.Attr('', { 'secnum' })))
    end
  end
end

function Pandoc(doc)
  local meta, blocks = doc.meta, doc.blocks

  -- the body's own `# Title` vs front matter `title:` (never both: pandoc would
  -- print its title block AND the heading)
  local fc = first_content(blocks)
  local has_h1 = fc and blocks[fc].t == 'Header' and blocks[fc].level == 1
  if meta.title then
    if not meta.pagetitle then meta.pagetitle = stringify(meta.title) end
    if not has_h1 then
      local sub = meta.subtitle and stringify(meta.subtitle)
      if not sub then
        local bits = {}
        if meta.author then bits[#bits + 1] = stringify(meta.author) end
        if meta.date then bits[#bits + 1] = stringify(meta.date) end
        sub = #bits > 0 and table.concat(bits, ' · ') or nil
      end
      local at = fc or (#blocks + 1)
      if sub then blocks:insert(at, pandoc.Para({ pandoc.Str(sub) })) end
      blocks:insert(at, pandoc.Header(1, meta.title))
      fc, has_h1 = at, true
    end
    meta.title, meta.subtitle = nil, nil
  elseif has_h1 and not meta.pagetitle then
    meta.pagetitle = stringify(blocks[fc].content)
  end
  if not meta.lang then meta.lang = 'en' end

  -- where the body starts: after the title and its subtitle paragraph
  local body_at = fc or 1
  if has_h1 then
    body_at = fc + 1
    if blocks[body_at] and blocks[body_at].t == 'Para' then body_at = body_at + 1 end
  end

  if truthy(meta.numbered) then number_headings(blocks, has_h1 and fc + 1 or 1) end

  if truthy(meta.toc) then
    local depth = tonumber(stringify(meta.toc)) or 3
    local rest = pandoc.Blocks({})
    for i = (has_h1 and fc + 1 or 1), #blocks do rest:insert(blocks[i]) end
    local list = pandoc.structure.table_of_contents(rest, { toc_depth = depth + (has_h1 and 1 or 0) })
    if list and #list.content > 0 then
      blocks:insert(body_at, pandoc.RawBlock('html', '</nav>'))
      blocks:insert(body_at, list)
      blocks:insert(body_at, pandoc.RawBlock('html',
        '<nav id="TOC" role="doc-toc"><p class="toc-title">Contents</p>'))
    end
  end
  meta.toc = nil   -- else pandoc's template prints its own (empty) <nav id="TOC">

  -- front matter theme / footer / clean → the same marker line the CSS reads
  local has_marker = false
  for _, b in ipairs(blocks) do if is_marker(b) then has_marker = true break end end
  if not has_marker and (meta.theme or meta.footer or truthy(meta.clean)) then
    local cls = 'doc'
    if meta.theme then cls = cls .. ' ' .. stringify(meta.theme) end
    if truthy(meta.clean) then cls = cls .. ' clean' end
    local foot = meta.footer and (' data-foot="' .. attr_escape(stringify(meta.footer)) .. '"') or ''
    blocks:insert(1, pandoc.RawBlock('html', '<div class="' .. cls .. '"' .. foot .. '></div>'))
  end

  if meta.paper then
    local size = stringify(meta.paper)
    if size:match('^[%w%s%.]+$') then
      blocks:insert(1, pandoc.RawBlock('html',
        '<style>@page { size: ' .. size .. ' } @page doc { size: ' .. size .. ' }</style>'))
    else
      pandoc.log.warn('paper: "' .. size .. '" ignored (use e.g. letter, a4, "a4 landscape")')
    end
  end

  doc.meta, doc.blocks = meta, blocks
  return doc
end

-- block transforms first, then the document pass (title / TOC see the result)
return {
  { CodeBlock = code_block, BulletList = bullet_list, Div = div, Para = para,
    RawBlock = raw_block, Table = label_table, Image = image },
  { Pandoc = Pandoc },
}
