-- ~/.config/rex/init.lua  (tracked at ~/.dotfiles/rex/init.lua; ./setup.sh links it)
-- Leader is ctrl+b. prefix+w = session picker (Rex's own rex.ui.pick: MRU, tab counts, last row closes/dismisses),
-- prefix+n = new session (rex.ui.pick over pick.sh --suggest: ~/jira/<date> default, tickets, folders; Twigly worktrees), prefix+, / . / $ = rename tab / pane / session.

-- ============================================================ basics
-- Cmd+K clears the focused terminal (Rex's canonical clear).
rex.bind("cmd+k", "pane.send_key", { key = "ctrl+l" })
-- Cmd+Shift+K = Rex's built-in session switcher.
rex.bind("shift+cmd+k", "session.switch")

-- ctrl+b twice sends a literal ctrl+b to the focused program (prefix-prefix).
rex.bind("ctrl+b>ctrl+b", "pane.send_key", { key = "ctrl+b" })

-- ============================================================ quick terminal (global hotkey)
-- ctrl+` pulls down the quake-style dropdown while Rex is focused (global key: Rex Settings > Interface > Quick Terminal) (pinned to the top: setup.sh REX_SETTINGS).
rex.bind("ctrl+`", "client.quick_terminal.toggle")

-- ============================================================ vim-aware HJKL
-- Forward the key into the editor when vim/nvim/vi owns the focused pane;
-- otherwise move Rex pane focus. Bound as a Lua function (not an action) so we
-- control "handled" explicitly: returning true consumes the key, returning
-- false lets the original key through to the program (the editor-forward path).
local TERM = "com.superlogical.terminal"

local function editor_owns_pane()
  local proc = rex.block.call(TERM, "process", {})
  if proc == nil or proc.foreground == nil then return false end
  local fg = proc.foreground
  local name = (fg.script or fg.argv0 or fg.name or ""):lower()
  if name == "" then return false end
  if name == "vi" or name == "view" or name == "fzf" then return true end
  return name:find("vim", 1, true) ~= nil
end

local function vim_nav(dir)
  return function()
    if editor_owns_pane() then
      return false -- not handled: let ctrl+h/j/k/l reach the editor
    end
    rex.session.focus_direction{ direction = dir, wrap = false }
    return true -- handled: pane focus moved, key consumed
  end
end

rex.bind("ctrl+h", vim_nav("left"))
rex.bind("ctrl+j", vim_nav("down"))
rex.bind("ctrl+k", vim_nav("up"))
rex.bind("ctrl+l", vim_nav("right"))

-- Ctrl+Shift+W: single-word autosuggestion accept in Zsh (sends Alt-f when not in vim/fzf)
rex.bind("shift+ctrl+w", function()
  if editor_owns_pane() then return false end
  rex.block.call(TERM, "write", { data = "\27f" })
  return true
end)

-- ============================================================ pane focus (prefix+hjkl)
rex.bind("ctrl+b>h", "pane.focus", { direction = "left",  wrap = false })
rex.bind("ctrl+b>j", "pane.focus", { direction = "down",  wrap = false })
rex.bind("ctrl+b>k", "pane.focus", { direction = "up",    wrap = false })
-- prefix+l is "last tab" below (ctrl+l navigates right)
rex.bind("ctrl+b>o", "pane.focus_next")

-- ============================================================ splits
-- Bound below next to the warm shell pool (prefix+- / " stacked, prefix+| / % side by side).

-- ============================================================ tabs / windows
rex.bind("ctrl+b>c", "client.tab.new")
rex.bind("ctrl+b>t", "client.tab.new")
rex.bind("ctrl+b>p", "client.tab.previous")
rex.bind("ctrl+b>,", "client.tab.rename")              -- ,
rex.bind("ctrl+b>shift+7", "client.tab.close")         -- & (kill window)
rex.bind("ctrl+b>shift+.", "client.tab.move.forward")  -- > (swap/move right)
rex.bind("ctrl+b>shift+,", "client.tab.move.backward") -- < (swap/move left)
-- Jump to the Nth tab in the *current* session (matching rex/tabs.lua's 1..N numbering;
-- `client.tab.goto` indexes across all sessions in vertical sidebar mode).
for i = 1, 9 do
  local name = "session_tab_" .. i
  rex.action{
    name  = name,
    title = "Go to Session Tab " .. i,
    run   = function(ctx)
      local view = rex.session.view{ session_id = ctx.session_id }
      local w = view and view.windows and view.windows[i]
      if w and w.window_id then
        rex.client.queue("session.select", { session_id = ctx.session_id, window_id = w.window_id })
      end
    end,
  }
  rex.bind("ctrl+b>" .. i, name)
end

-- ============================================================ last tab / last workspace
local function current_window_id(ctx)
  local d = rex.session.describe_block{ block_id = ctx.block_id }
  if d == nil or d.block == nil then return nil end
  return d.block.window_id
end

-- prefix+l / prefix+L flip between the last two tabs / sessions. The first press asks the focus history for another
-- tab / session, so moves inside one tab (the scratch terminal) don't count; after that the pair is flipped.
local flip_tabs, flip_sessions = {}, {}   -- flip_tabs per session

local function flip_to(m, here, show, filter)
  local there = (m.to == nil or m.to == here) and m.from or nil
  if there and there ~= here then
    m.from, m.to = here, there
    return show(there)
  end
  m.from, m.to = here, nil
  local r = rex.call("focus_history.reverse", filter)
  if r and r.reversed then
    rex.client.queue("session.select", { session_id = r.session_id, window_id = r.window_id })
  else
    rex.client.queue("client.navigate.back")
  end
end

rex.action{
  name  = "last_tab",
  title = "Last Tab / Window",
  run   = function(ctx)
    flip_tabs[ctx.session_id] = flip_tabs[ctx.session_id] or {}
    local here = current_window_id(ctx)
    flip_to(flip_tabs[ctx.session_id], here, function(id) rex.client.queue("session.select", { session_id = ctx.session_id, window_id = id }) end,
      { session_id = ctx.session_id, not_window_id = here })
  end,
}

rex.action{
  name  = "last_workspace",
  title = "Last Workspace / Session",
  run   = function(ctx)
    flip_to(flip_sessions, ctx.session_id, function(id) rex.client.queue("session.select", { session_id = id }) end,
      { not_session_id = ctx.session_id })
  end,
}

rex.bind("ctrl+b>l", "last_tab")
rex.bind("ctrl+b>shift+l", "last_workspace")

-- ============================================================ panes
rex.bind("ctrl+b>z", "pane.zoom")
rex.bind("ctrl+b>shift+1", "pane.move_to_new_tab") -- ! break pane
rex.bind("ctrl+b>x", "pane.close")
rex.bind("ctrl+b>u", "client.undo_close")          -- undo last closed pane/tab/session

-- ============================================================ sessions: picker, new, rename
-- Actions only ask / pick, then hand slow work to a detached command and return;
-- rex/pick.sh / rexssh.py show a new session with `rex -C CLIENT do session.select` (needs Remote Control on).
local HOME = os.getenv("HOME")
local DOT = HOME .. "/.dotfiles"
local PICK = DOT .. "/rex/pick.sh"
-- Homebrew bash directly (env bash is 3.2 here, pick.sh would start twice)
local BASH = "/opt/homebrew/bin/bash"
local f = io.open(BASH); if f then f:close() else BASH = "/usr/local/bin/bash" end
local LAZYGIT = "/opt/homebrew/bin/lazygit"
local lf = io.open(LAZYGIT); if lf then lf:close() else LAZYGIT = "/usr/local/bin/lazygit" end
local LG_CFG = HOME .. "/.config/lazygit/config.yml," .. DOT .. "/rex/lazygit-rex.yml"
local REX_DIR = HOME .. "/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS"
local TERM_SHELL = "com.superlogical.terminal.shell"
local ENV = { env = { PATH = HOME .. "/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:" .. REX_DIR } }

local function sh(argv) local r = rex.exec(argv, ENV); return r and r.ok, r and (r.stdout or ""):gsub("%s+$", "") or "" end
local function bg(argv) assert(rex.exec.start(argv, { env = ENV.env, detach = true })) end

-- the window holding ctx.block_id (else the active one)
local function window_of(ctx)
  local view = assert(rex.session.view{ session_id = ctx.session_id })
  for _, w in ipairs(view.windows or {}) do
    for _, layer in ipairs(w.layers or {}) do
      for _, b in ipairs(layer.blocks or {}) do
        if b.block_id == ctx.block_id then return w end
      end
    end
  end
  for _, w in ipairs(view.windows or {}) do
    if w.window_id == view.active_window_id then return w end
  end
end

-- worktree_on_create as bash/worktree.sh sees it: "on …" | "off …" | "ask"
local function wt_state() local _, s = sh({ DOT .. "/bash/worktree.sh", "--state" }); return s end

-- Place a detached block into a new floating layer (Rex requires an anchor block to move beside)
local function attach_floating(sid, wid, block_id, bounds, label)
  local new = assert(rex.session.new_layer{
    session_id = sid, window_id = wid, bounds = bounds, focus = false,
    layout = rex.layout.block{ flavor = TERM_SHELL, label = "slot",
      options = { command = { "/bin/sleep", "10" }, shell = "none", exit = { on_completion = true } } },
  })
  local slot = new.block_ids[1]
  rex.call("session.move_block", { session_id = sid, block_id = block_id, anchor_block_id = slot, direction = "vertical" })
  rex.call("block.close", { session_id = sid, block_id = slot })
  rex.call("session.set_block_label", { session_id = sid, block_id = block_id, label = label })
  rex.call("session.focus_block", { session_id = sid, block_id = block_id })
end

-- prefix+w: Rex's own picker (rex.ui.pick) over live sessions (MRU, current last), saved sesh rows (MRU), ssh hosts,
-- folded zoxide dirs (pick.sh --rows, cached by --refresh). Typed text that matches nothing = new session (pick.sh --new).
-- Last row "Close / dismiss…" = multi-pick; live sessions are killed, saved/ssh/zoxide rows dismissed (pick.sh --dismiss).
local ROWS = HOME .. "/Library/Caches/dotfiles/pick-rows.tsv"
local MRU = HOME .. "/Library/Caches/dotfiles/session-mru.txt"

local function mru_rank()
  local rank, n = {}, 0
  local f = io.open(MRU)
  if not f then return rank end
  for line in f:lines() do
    if line ~= "" and not rank[line] then n = n + 1; rank[line] = n end
  end
  f:close()
  return rank
end

-- mru_touch(names): move names to the top of session-mru.txt (first = most recent), keep 200
local function mru_touch(names)
  local out, seen = {}, {}
  for _, n in ipairs(names) do if n ~= "" and not seen[n] then out[#out + 1] = n; seen[n] = true end end
  local f = io.open(MRU)
  if f then
    for line in f:lines() do if line ~= "" and not seen[line] and #out < 200 then out[#out + 1] = line; seen[line] = true end end
    f:close()
  end
  local w = io.open(MRU .. ".tmp", "w")
  if w then w:write(table.concat(out, "\n") .. "\n"); w:close(); os.rename(MRU .. ".tmp", MRU) end
end

-- session_rows(cur_sid): rows {kind, name, path, cmd, detail} in display order, plus the current session's label
local function session_rows(cur_sid)
  local rank, rows, live, cur_label = mru_rank(), {}, { ["quick-terminal"] = true }, ""
  local sessions = {}
  for i, s in ipairs((rex.call("session.list") or {}).sessions or {}) do
    if s.label ~= "quick-terminal" then sessions[#sessions + 1] = { s = s, i = i } end
    if s.session_id == cur_sid then cur_label = s.label end
  end
  table.sort(sessions, function(a, b)
    local ac, bc = a.s.session_id == cur_sid, b.s.session_id == cur_sid
    if ac ~= bc then return not ac end   -- current session last, so the first row is the most recent other one
    local ra, rb = rank[a.s.label] or 1e9, rank[b.s.label] or 1e9
    if ra ~= rb then return ra < rb end
    return a.i < b.i
  end)
  for _, x in ipairs(sessions) do
    local s = x.s
    live[s.label] = true
    local v = rex.call("session.view", { session_id = s.session_id })
    local n = v and v.windows and #v.windows or 0
    rows[#rows + 1] = { kind = "live", name = s.label, path = s.session_id, cmd = "",
      detail = (n == 0 and "" or n == 1 and "1 tab" or n .. " tabs") .. (s.session_id == cur_sid and " · here" or "") }
  end
  local f = io.open(ROWS)
  if not f then sh({ BASH, PICK, "--refresh" }); f = io.open(ROWS) end
  if f then
    local saved, rest = {}, {}
    for line in f:lines() do
      local kind, name, path, cmd, detail = line:match("^(.-)\t(.-)\t(.-)\t(.-)\t(.*)$")
      if kind and kind ~= "" and not live[name] then
        local r = { kind = kind, name = name, path = path, cmd = cmd, detail = detail, i = #saved + #rest }
        if kind == "open" then saved[#saved + 1] = r else rest[#rest + 1] = r end
      end
    end
    f:close()
    table.sort(saved, function(a, b)
      local ra, rb = rank[a.name] or 1e9, rank[b.name] or 1e9
      if ra ~= rb then return ra < rb end
      return a.i < b.i
    end)
    for _, list in ipairs({ saved, rest }) do for _, r in ipairs(list) do rows[#rows + 1] = r end end
  end
  return rows, cur_label
end

-- pick items for rows: id "row:N" (typed text never looks like one)
local ICON = { live = "terminal", open = "star", ssh = "server", dir = "folder" }
local function pick_items(rows)
  local items = {}
  for i, r in ipairs(rows) do
    local it = { id = "row:" .. i, title = r.name, icon = ICON[r.kind] or "folder" }
    if r.kind == "live" then it.detail = r.detail ~= "" and r.detail or nil
    elseif r.kind == "ssh" then it.detail = "ssh"
    elseif r.kind == "dir" then it.subtitle = r.detail; it.detail = "zoxide"
    else it.subtitle = r.detail ~= "" and r.detail or nil; it.detail = "saved" end
    items[i] = it
  end
  return items
end

rex.action{
  name = "pick_session",
  title = "Pick Session (sesh + live)",
  run = function(ctx)
    local client = ctx.client_id or ""
    local rows, cur_label = session_rows(ctx.session_id)
    rex.exec.start({ BASH, PICK, "--refresh" }, { detach = true, env = ENV.env })
    local items = pick_items(rows)
    items[#items + 1] = { id = "dismiss", title = "Close / dismiss…", icon = "gear" }
    local id = rex.ui.pick{ title = "Session", confirm = "Open", allow_other = true, items = items }
    if type(id) == "table" then id = id.text or (id.ids and id.ids[1]) end
    if not id then return end
    if id == "dismiss" then
      local ids = rex.ui.pick{ title = "Close sessions / dismiss rows", confirm = "Close", multiple = true, items = pick_items(rows) }
      for _, d in ipairs(ids or {}) do
        local r = rows[tonumber(d:match("^row:(%d+)$") or "")]
        if r then sh({ BASH, PICK, "--dismiss", r.kind, r.name, r.path }) end
      end
      return
    end
    local r = rows[tonumber(id:match("^row:(%d+)$") or "")]
    if not r then   -- typed text: new session (~/jira/NAME or a path), as prefix+n without worktrees
      if id:match("%S") then bg({ BASH, PICK, "--new", client, id }) end
      return
    end
    mru_touch({ r.name, cur_label })
    if r.kind == "live" then rex.client.queue("session.select", { session_id = r.path })
    elseif r.kind == "ssh" then bg({ DOT .. "/rex/rexssh.py", r.name, "--client", client })
    else bg({ BASH, PICK, "--open", client, r.name, r.path, r.cmd }) end
  end,
}

-- prefix+n: Rex's own picker over `pick.sh --suggest` rows (default ~/jira/<date> first, ~/jira folders, Bansho tickets,
-- zoxide/sesh folders); typed text = NAME (-> ~/jira/NAME) or a path (created as-is). Last row flips worktree_on_create.
-- A new plain name asks worktrees y/n (only while unset) and which repos, then `pick.sh --new` makes it and opens it.
local NEW_ICON = { default = "plus", jira = "folder", ticket = "tag", zoxide = "folder", sesh = "star" }

-- new_rows(): rows {kind, value, note} from pick.sh --suggest
local function new_rows()
  local rows = {}
  local _, out = sh({ BASH, PICK, "--suggest" })
  for line in (out .. "\n"):gmatch("(.-)\n") do
    local kind, value, note = line:match("^(.-)\t(.-)\t(.*)$")
    if kind and value ~= "" then rows[#rows + 1] = { kind = kind, value = value, note = note } end
  end
  return rows
end

-- new_items(rows, wt): pick items in prefix+w's style (title name, subtitle path/summary, detail kind) + the worktrees row
local function new_items(rows, wt)
  local items = {}
  for i, r in ipairs(rows) do
    local it = { id = "row:" .. i, title = r.value, icon = NEW_ICON[r.kind] or "folder", detail = r.note }
    if r.kind == "default" then it.subtitle = "~/jira/" .. r.value; it.detail = "new"
    elseif r.kind == "ticket" then it.subtitle = r.note ~= "" and r.note or nil; it.detail = "ticket"
    elseif r.kind == "zoxide" or r.kind == "sesh" then
      it.title = r.value:match("([^/]+)$") or r.value; it.subtitle = r.value; it.detail = r.kind == "sesh" and "saved" or "zoxide" end
    items[i] = it
  end
  local on = wt:match("^on") and "on" or wt:match("^off") and "off" or "ask"
  items[#items + 1] = { id = "wt", title = "Worktrees for new names: " .. on, icon = "branch",
    detail = wt:match(" env$") and "env WORKTREE_ON_CREATE wins" or "select to flip" }
  return items
end

-- unwrap a rex.ui.pick result (plain id, or {text=…} / {ids=…})
local function picked(id)
  if type(id) == "table" and not id[1] then return id.text or (id.ids and id.ids[1]) end
  return id
end

-- twigly_repos(): the repo paths of ~/external/twigly.toml (what worktrees are made for)
local function twigly_repos()
  local out, tf = {}, io.open(HOME .. "/external/twigly.toml")
  if not tf then return out end
  for line in tf:lines() do local p = line:match('^path = "(.*)"$'); if p then out[#out + 1] = p end end
  tf:close()
  return out
end

rex.action{
  name = "new_session",
  title = "New Named Session",
  run = function(ctx)
    local client = ctx.client_id or ""
    local rows, id = new_rows(), nil
    while true do
      local wt = wt_state()
      id = picked(rex.ui.pick{ title = "New session: name (→ ~/jira/NAME) or path", confirm = "Create", allow_other = true,
        items = new_items(rows, wt) })
      if id ~= "wt" then break end
      sh({ DOT .. "/bash/worktree.sh", "--set", wt:match("^on") and "false" or "true" })
    end
    if not id then return end
    local r = rows[tonumber(id:match("^row:(%d+)$") or "")]
    local input = r and r.value or id:match("^%s*(.-)%s*$")
    if input ~= "/" then input = input:gsub("/+$", "") end
    if input == "" then input = select(2, sh({ BASH, PICK, "--default-name" })) end
    local argv = { BASH, PICK, "--new", client, input }
    local is_path = input:find("/") or input == "~" or input == "." or input == ".."
    local _, target = sh({ BASH, PICK, "--expand-path", input })
    if not is_path and not sh({ "/bin/test", "-d", target }) then
      local wt = wt_state()
      if wt == "ask" then
        local yes = picked(rex.ui.pick{ title = "Worktrees for " .. input .. "? (saved; palette: New Session Worktrees On/Off)",
          confirm = "Create", items = {
            { id = "true", title = "Yes, worktrees", icon = "branch" },
            { id = "false", title = "No, plain folder", icon = "folder" } } })
        if not yes then return end
        sh({ DOT .. "/bash/worktree.sh", "--set", yes })
        wt = yes == "true" and "on" or "off"
      end
      local repos = wt:match("^on") and twigly_repos() or {}
      if #repos > 0 then
        local items = {}
        for i, p in ipairs(repos) do items[i] = { id = p, title = p:match("([^/]+)$") or p, subtitle = p, icon = "branch", selected = true } end
        local ids = rex.ui.pick{ title = "Worktrees for " .. input .. " (untick to skip)", confirm = "Create", multiple = true, items = items }
        if ids == nil then return end
        if type(ids) == "table" and ids.ids then ids = ids.ids end
        for _, p in ipairs(type(ids) == "table" and ids or { ids }) do argv[#argv + 1] = p end
      end
    end
    bg(argv)
  end,
}

rex.action{
  name = "toggle_new_session_worktrees",
  title = "New Session Worktrees On/Off",
  run = function()
    local on = wt_state():match("^on") ~= nil
    sh({ DOT .. "/bash/worktree.sh", "--set", on and "false" or "true" })
  end,
}

rex.bind("ctrl+b>w", "pick_session")
rex.bind("ctrl+b>n", "new_session")
rex.bind("ctrl+b>shift+s", "session.switch")         -- Rex's own switcher
rex.bind("ctrl+b>shift+4", "session.rename")         -- $
rex.bind("ctrl+b>.", "pane.rename")
-- title/tab bar visibility: cycles always / on hover / hidden (setup.sh: alwaysShow, tabs on top)
rex.bind("ctrl+b>shift+t", "client.setting.interface.toolbar.auto_hide_toolbar")
-- prefix+b: numbered tabs on top <-> tab sidebar on the left (drag its edge to resize); saved as rex_tabs in ~/external/dotfiles.toml
-- usage: ctrl+b b, or `rex do toggle_tab_layout`; ./setup.sh check / fix keeps the app on the saved choice
local function rex_default(key) local _, v = sh({ "/usr/bin/defaults", "read", "com.superlogical.rex", "Workspace." .. key }); return v end
local function save_setting(key, value)
  local path, out, done = HOME .. "/external/dotfiles.toml", {}, false
  local f = io.open(path); if not f then return end
  for line in f:lines() do
    if line:match("^%s*" .. key .. "%s*=") then line, done = key .. " = " .. value, true end
    out[#out + 1] = line
  end
  f:close()
  if not done then out[#out + 1] = "\n# Rex prefix+b: \"top\" = numbered tabs on top, \"left\" = tab sidebar\n" .. key .. " = " .. value end
  f = io.open(path, "w"); f:write(table.concat(out, "\n") .. "\n"); f:close()
end
rex.action{
  name = "toggle_tab_layout",
  title = "Tabs: Top / Left Sidebar",
  run = function()
    local left = rex_default("tabStyle") ~= "vertical"   -- true: we are switching to the sidebar
    rex.client.queue("client.setting.interface.toolbar.layout", { value = left and "left" or "above" })
    if left and rex_default("sidebarCollapsed") == "1" then rex.client.queue("client.sidebar.toggle") end
    save_setting("rex_tabs", left and '"left"' or '"top"')
  end,
}
rex.bind("ctrl+b>b", "toggle_tab_layout")

-- ============================================================ copy mode / paste / help
rex.bind("ctrl+b>[", "pane.copy_mode.enter")
rex.bind("ctrl+b>shift+/", "pane.copy_mode.enter") -- ?
rex.bind("ctrl+b>]", "pane.paste")


-- ============================================================ layout cycle -> rebalance


-- ============================================================ copy paths/output, scrollback, agents, layouts
-- popup(ctx, label, argv[, bounds]): a float over the current tab running argv; it closes when argv exits
local function popup(ctx, label, argv, bounds)
  local w = window_of(ctx)
  if not w then return end
  assert(rex.session.new_layer{
    session_id = ctx.session_id, window_id = w.window_id, bounds = bounds or { 0.06, 0.06, 0.88, 0.88 }, focus = true,
    layout = rex.layout.block{ flavor = TERM_SHELL, label = label, options = { command = argv, exit = { on_completion = true } } },
  })
end
-- prefix+g (again or `q`: hides to detached pane; `Q`: quits) / palette "! Git Push": lazygit (full-window) / git push (small popup).
-- Keeps lazygit alive as a detached `lazygit@<repo>` block (up to 3 per session) so re-opening is instant without reloading.
local lg_came_from, lg_repo = {}, {}

local function path_exists(p)
  local fh = io.open(p)
  if fh then fh:close(); return true end
  return false
end

local function find_git_root(dir)
  if not dir or dir == "" then return nil end
  dir = dir:gsub("/+$", "")
  while dir ~= "" do
    if path_exists(dir .. "/.git/HEAD") or path_exists(dir .. "/.git") then
      return dir
    end
    local parent = dir:match("^(.+)/[^/]+$")
    if not parent or parent == dir then break end
    dir = parent
  end
  return nil
end

local function block_process(sid, block_id)
  local r = rex.call("block.method", { session_id = sid, block_id = block_id, method = "process", args = {} })
  return r and (r.result or r)
end

local function hide_lazygit(sid, block_id, wid, force_detach)
  local proc = block_process(sid, block_id)
  local fg = proc and proc.foreground
  local fg_name = fg and ((fg.name or fg.argv0 or ""):lower()) or ""
  if not force_detach and fg_name ~= "" and not fg_name:find("lazygit", 1, true) then
    rex.call("block.close", { session_id = sid, block_id = block_id })
    if wid and lg_came_from[wid] then
      rex.call("session.focus_block", { session_id = sid, block_id = lg_came_from[wid] })
    end
    return
  end
  local repo = lg_repo[block_id]
  if not repo then
    local cwd = proc and ((fg and fg.cwd) or (proc.child and proc.child.cwd))
    repo = find_git_root(cwd) or cwd or ""
  end
  if repo ~= "" then lg_repo[block_id] = repo end
  -- Keep at most 3 detached lazygit panes per session
  local detached = {}
  for _, b in ipairs((rex.call("session.list_blocks", { session_id = sid }) or {}).blocks or {}) do
    if b.placement == "detached" and (b.label or ""):match("^lazygit@") and b.block_id ~= block_id then
      if repo ~= "" and b.label == "lazygit@" .. repo then
        rex.call("block.close", { session_id = sid, block_id = b.block_id })
      else
        detached[#detached + 1] = b.block_id
      end
    end
  end
  while #detached >= 3 do
    rex.call("block.close", { session_id = sid, block_id = table.remove(detached, 1) })
  end
  rex.call("session.set_block_label", { session_id = sid, block_id = block_id, label = "lazygit@" .. repo })
  rex.call("session.detach_block", { session_id = sid, block_id = block_id })
  if wid and lg_came_from[wid] then
    rex.call("session.focus_block", { session_id = sid, block_id = lg_came_from[wid] })
  end
end

local function git_popup(mode)
  return function(ctx)
    local sid, w = ctx.session_id, window_of(ctx)
    if not w then return end
    if mode == "ui" then
      local d = rex.session.describe_block{ block_id = ctx.block_id }
      if d and d.block and d.block.label == "lazygit" then
        hide_lazygit(sid, ctx.block_id, w.window_id, false)
        return
      end
      local proc = block_process(sid, ctx.block_id)
      local cwd = proc and ((proc.foreground and proc.foreground.cwd) or (proc.child and proc.child.cwd)) or HOME
      cwd = cwd:gsub("/+$", "")
      local repo = find_git_root(cwd)
      -- Reuse a matching hidden detached lazygit pane if available (instant, zero reload)
      local warm_id, warm_repo = nil, nil
      for _, b in ipairs((rex.call("session.list_blocks", { session_id = sid }) or {}).blocks or {}) do
        local rpath = b.placement == "detached" and (b.label or ""):match("^lazygit@(.+)$")
        if rpath then
          if repo and rpath == repo then
            warm_id, warm_repo = b.block_id, rpath
            break
          elseif not repo and rpath:sub(1, #cwd + 1) == cwd .. "/" then
            warm_id, warm_repo = b.block_id, rpath
            break
          end
        end
      end
      lg_came_from[w.window_id] = w.focused_block_id
      if warm_id then
        lg_repo[warm_id] = warm_repo
        attach_floating(sid, w.window_id, warm_id, { 0, 0, 1, 1 }, "lazygit")
        return
      end
      if repo then
        local new = assert(rex.session.new_layer{
          session_id = sid, window_id = w.window_id, focus = true, bounds = { 0, 0, 1, 1 },
          layout = rex.layout.block{ flavor = TERM_SHELL, label = "lazygit", options = {
            command = { LAZYGIT, "-p", repo, "-ucf", LG_CFG },
            cwd = repo, shell = "none", env = ENV.env, exit = { on_completion = true },
          } },
        })
        if new.block_ids and new.block_ids[1] then lg_repo[new.block_ids[1]] = repo end
        return
      end
      local env = { PATH = ENV.env.PATH, REX_LAZYGIT_CFG = LG_CFG }
      assert(rex.session.new_layer{
        session_id = sid, window_id = w.window_id, focus = true, bounds = { 0, 0, 1, 1 },
        layout = rex.layout.block{ flavor = TERM_SHELL, label = "lazygit", options = {
          command = { BASH, DOT .. "/rex/git.sh", "ui", cwd },
          shell = "none", env = env, exit = { on_completion = true },
        } },
      })
      return
    end
    local proc = block_process(sid, ctx.block_id)
    local cwd = proc and ((proc.foreground and proc.foreground.cwd) or (proc.child and proc.child.cwd)) or HOME
    assert(rex.session.new_layer{
      session_id = sid, window_id = w.window_id, focus = true,
      bounds = { 0.2, 0.25, 0.6, 0.5 },
      layout = rex.layout.block{ flavor = TERM_SHELL, label = "git push", options = {
        command = { BASH, DOT .. "/rex/git.sh", mode, cwd }, shell = "none", exit = { on_completion = true } } },
    })
  end
end
rex.action{ name = "lazygit", title = "LazyGit", run = git_popup("ui") }
rex.action{ name = "lazygit_hide", title = "Hide LazyGit", run = function(ctx)
  local w = window_of(ctx)
  hide_lazygit(ctx.session_id, ctx.block_id, w and w.window_id, true)
end }
rex.bind("ctrl+b>g", "lazygit")
rex.action{ name = "git_push", title = "! Git Push", category = "Dotfiles",
  description = "git push -u the pane's repo; asks before --force-with-lease if that fails.", run = git_popup("push") }
local COPY = DOT .. "/rex/copy-path.py"

-- ============================================================ warm 1-slot shell pool (instant splits + first scratch)
-- Keeps at most 1 idle detached shell ("shell@warm", ~4 MB RSS) per session once used; replenished in the background.
local function pane_cwd(block_id)
  local r = rex.block.call(TERM, "process", { block_id = block_id })
  return r and ((r.foreground and r.foreground.cwd) or (r.child and r.child.cwd))
end

local function sh_quote(s) return "'" .. s:gsub("'", "'\\''") .. "'" end

local function warm_shell(sid)
  for _, b in ipairs((rex.call("session.list_blocks", { session_id = sid }) or {}).blocks or {}) do
    if b.placement == "detached" and b.label == "shell@warm" then return end
  end
  rex.call("session.new_block", {
    session_id = sid, flavor = TERM_SHELL, label = "shell@warm",
    options = { exit = { on_completion = true } },
  })
end

local function take_warm_shell(sid)
  local id = nil
  for _, b in ipairs((rex.call("session.list_blocks", { session_id = sid }) or {}).blocks or {}) do
    if b.placement == "detached" and b.label == "shell@warm" then
      if not id then id = b.block_id
      else rex.call("block.close", { session_id = sid, block_id = b.block_id }) end
    end
  end
  if id then
    rex.call("session.new_block", {
      session_id = sid, flavor = TERM_SHELL, label = "shell@warm",
      options = { exit = { on_completion = true } },
    })
  end
  return id
end

local function cd_warm_shell(block_id, cwd)
  if cwd and cwd ~= "" then
    rex.block.call(TERM, "write", { block_id = block_id, data = " cd -- " .. sh_quote(cwd) .. " && clear\r" })
  end
end

local function fast_split(pane_dir, move_dir)
  return function(ctx)
    local sid = ctx.session_id
    local cwd = pane_cwd(ctx.block_id)
    local id = take_warm_shell(sid)
    if id then
      rex.call("session.move_block", {
        session_id = sid, block_id = id, anchor_block_id = ctx.block_id, direction = move_dir, side = "after",
      })
      rex.call("session.set_block_label", { session_id = sid, block_id = id, label = "shell" })
      rex.call("session.focus_block", { session_id = sid, block_id = id })
      cd_warm_shell(id, cwd)
    else
      rex.client.queue("pane.split", { direction = pane_dir })
      warm_shell(sid)
    end
  end
end

rex.action{ name = "split_down",  title = "Split Down (warm)",  run = fast_split("down",  "vertical") }
rex.action{ name = "split_right", title = "Split Right (warm)", run = fast_split("right", "horizontal") }
rex.bind("ctrl+b>-", "split_down")
rex.bind("ctrl+b>shift+\\", "split_right") -- |
rex.bind("ctrl+b>shift+5", "split_right")  -- %
rex.bind("ctrl+b>shift+'", "split_down")   -- "

-- prefix+/: this tab's scratch terminal (bottom 40%, the pane's folder). Again hides it: the pane is detached, so
-- it keeps running with nothing on screen, labelled with its tab until it is brought back.
local SCRATCH_BOUNDS = { 0, 0.6, 1, 0.4 }
local came_from = {} -- window_id -> the pane to focus again on hide

local function has_block(layer, id)
  for _, b in ipairs(layer.blocks or {}) do if b.block_id == id then return true end end
  return false
end

rex.action{ name = "scratch", title = "Toggle Scratch Terminal", run = function(ctx)
  local sid, w = ctx.session_id, window_of(ctx)
  if not w then return end
  local function call(method, args) args.session_id = sid; return assert(rex.call(method, args)) end
  for _, layer in ipairs(w.layers or {}) do
    for _, b in ipairs(layer.kind == "floating" and layer.blocks or {}) do
      if b.label == "scratch" then
        if layer.state == "minimized" or not has_block(layer, w.focused_block_id) then
          came_from[w.window_id] = w.focused_block_id
          call("session.set_layer_state", { layer_id = layer.layer_id, state = "normal", focus = true })
        else
          call("session.set_block_label", { block_id = b.block_id, label = "scratch@" .. w.window_id })
          call("session.detach_block", { block_id = b.block_id })
          if came_from[w.window_id] then rex.call("session.focus_block", { session_id = sid, block_id = came_from[w.window_id] }) end
        end
        return
      end
    end
  end

  -- hidden or not made yet; also close hidden ones whose tab is gone
  local tabs, hidden = {}, nil
  for _, x in ipairs(rex.session.view{ session_id = sid }.windows or {}) do tabs[x.window_id] = true end
  for _, b in ipairs(call("session.list_blocks", {}).blocks or {}) do
    local tab = b.placement == "detached" and (b.label or ""):match("^scratch@(.+)$")
    if tab == w.window_id then hidden = b.block_id
    elseif tab and not tabs[tab] then rex.call("block.close", { session_id = sid, block_id = b.block_id }) end
  end
  came_from[w.window_id] = w.focused_block_id

  if hidden then
    attach_floating(sid, w.window_id, hidden, SCRATCH_BOUNDS, "scratch")
  else
    local cwd = pane_cwd(ctx.block_id)
    local warm = take_warm_shell(sid)
    if warm then
      attach_floating(sid, w.window_id, warm, SCRATCH_BOUNDS, "scratch")
      cd_warm_shell(warm, cwd)
    else
      assert(rex.session.new_layer{
        session_id = sid, window_id = w.window_id, bounds = SCRATCH_BOUNDS, focus = true,
        layout = rex.layout.block{ flavor = TERM_SHELL, label = "scratch", options = { cwd = cwd, exit = { on_completion = true } } },
      })
      warm_shell(sid)
    end
  end
end }
rex.bind("ctrl+b>/", "scratch")

-- prefix+f hint paths/URLs/ids on screen (letters copy, shift+letter pastes); prefix+y copy last output;
-- prefix+F fzf over scrollback (enter copy, ^o paste); prefix+e scrollback in nvim
-- prefix+f: gather the pane's context here (in-process calls, ~1 ms each), write it to one cache file (the screen
-- text is too big for env), open the float running `copy-path.py overlay` (it reads + deletes the file).
-- The stamp file's mtime is the key-press time: the overlay logs ms=<stamp -> first draw>.
local COPY_CTX = HOME .. "/Library/Caches/dotfiles/copy-path.ctx.json"
local COPY_STAMP = HOME .. "/Library/Caches/dotfiles/copy-path.stamp"

-- the pane's window and [x, y, w, h] (fractions of the tab) where it is shown (tiled layer, or whole tab when zoomed)
local function tiled_rect(view, block_id)
  local function walk(n)
    if n.block_id then return n.block_id == block_id and n.rect or nil end
    local sp = n.split
    return sp and (walk(sp.before or {}) or walk(sp.after or {})) or nil
  end
  for _, w in ipairs(view.windows or {}) do
    for _, layer in ipairs(w.layers or {}) do
      local rect = layer.kind == "tiled" and layer.layout and walk(layer.layout)
      -- a zoomed pane fills the window although its layout rect is unchanged
      if rect then return w.window_id, w.tiled_zoomed_block_id == block_id and { 0, 0, 1, 1 } or rect end
    end
  end
end

rex.action{ name = "copy_path", title = "Copy Path (hints)", run = function(ctx)
  local st = io.open(COPY_STAMP, "w"); if st then st:close() end
  local sid, bid = ctx.session_id, ctx.block_id
  local wid, rect = tiled_rect(assert(rex.session.view{ session_id = sid }), bid)
  if not wid then return end
  local function call(m, a) a = a or {}; a.block_id = bid; return rex.block.call(TERM, m, a) end
  local proc, title, size = call("process"), call("title"), call("size")
  local screen = call("format", { area = { from = { tag = "active", x = 0, y = 0 } } })
  local fg = proc and proc.foreground or {}
  local h = assert(io.open(COPY_CTX, "w"))
  h:write(rex.json.encode({
    session = sid, pane_id = bid, frac = rect, process_ok = proc ~= nil,
    argv0 = fg.argv0 or fg.name or "", cwd = fg.cwd or (proc and proc.child and proc.child.cwd),
    title = title and title.title, rows = size.rows, columns = size.columns, screen = screen and screen.content or "",
  }))
  h:close()
  assert(rex.session.new_layer{
    session_id = sid, window_id = wid, focus = true, bounds = rect, -- exactly over the pane: the others stay untouched
    layout = rex.layout.block{ flavor = TERM_SHELL, label = "copy-path", options = {
      command = { COPY, "overlay" }, shell = "none", exit = { on_completion = true },
      env = { PATH = ENV.env.PATH, COPY_PATH_CTX = COPY_CTX },
    } },
  })
end }
rex.action{ name = "copy_output", title = "Copy Last Command Output", run = function(ctx) bg({ COPY, "copy-output", ctx.session_id, ctx.block_id }) end }
rex.action{ name = "grab_scrollback", title = "Grab from Scrollback (fzf)",
  run = function(ctx)
    -- over the pane itself (the other panes stay as they are); a pane too small for fzf gets the 88% popup
    local wid, rect = tiled_rect(assert(rex.session.view{ session_id = ctx.session_id }), ctx.block_id)
    local size = rex.block.call(TERM, "size", { block_id = ctx.block_id })
    local fits = wid and size and size.columns >= 20 and size.rows >= 8
    popup(ctx, "grab", { COPY, "grab", ctx.session_id, ctx.block_id }, fits and rect or nil)
  end }
rex.action{ name = "edit_scrollback", title = "Edit Scrollback in nvim",
  run = function(ctx)
    popup(ctx, "scrollback", { "/bin/bash", "-c",
      'f=$(mktemp -t scrollback).txt && rex capture -s "$1" -b "$2" --unwrap --trim > "$f" && exec nvim + "$f"',
      "scrollback", ctx.session_id, ctx.block_id })
  end }
rex.bind("ctrl+b>f", "copy_path")
rex.bind("ctrl+b>y", "copy_output")
rex.bind("ctrl+b>shift+f", "grab_scrollback")
rex.bind("ctrl+b>e", "edit_scrollback")

-- prefix+a: Rex's own picker over panes reporting a program status (Claude, long zsh commands…) in every session,
-- newest update first; enter shows that session, tab and pane.
-- agent_rows(): rows {sid, block, window, label, title, app, state}
local function agent_rows()
  local out = {}
  for _, s in ipairs((rex.call("session.list") or {}).sessions or {}) do
    local sid, tabs = s.session_id, nil
    local bl = rex.call("session.list_blocks", { session_id = sid })
    if not bl then pcall(rex.call, "session.attach", { session_id = sid }); bl = rex.call("session.list_blocks", { session_id = sid }) end
    for _, b in ipairs((bl or {}).blocks or {}) do
      local st = b.placement == "placed"
        and rex.call("block.method", { session_id = sid, block_id = b.block_id, method = "program_status", args = {} })
      local p = st and st.records and st.records[1]
      if p then
        if not tabs then
          tabs = {}
          for _, w in ipairs((rex.call("session.view", { session_id = sid }) or {}).windows or {}) do tabs[w.window_id] = w.label end
        end
        out[#out + 1] = { sid = sid, block = b.block_id, window = b.window_id, label = s.label, at = p.updated_at or "",
          title = s.label .. " · " .. (tabs[b.window_id] or ""), app = p.effective_app or p.app or "?", state = p.state or "" }
      end
    end
  end
  table.sort(out, function(a, b) return a.at > b.at end)
  return out
end

rex.action{ name = "pick_agent", title = "Pick Agent Pane",
  run = function(ctx)
    local rows, items = agent_rows(), {}
    if #rows == 0 then return rex.ui.input{ title = "No panes report a program status (Claude, long commands)" } end
    for i, r in ipairs(rows) do
      items[i] = { id = "row:" .. i, title = r.title, subtitle = r.app, detail = r.state,
        icon = r.state == "working" and "clock" or r.app:match("^claude") and "person" or "terminal" }
    end
    local id = picked(rex.ui.pick{ title = "Agents", confirm = "Show", items = items })
    local r = id and rows[tonumber(id:match("^row:(%d+)$") or "")]
    if not r then return end
    local cur = ""
    for _, s in ipairs((rex.call("session.list") or {}).sessions or {}) do if s.session_id == ctx.session_id then cur = s.label end end
    mru_touch({ r.label, cur })
    rex.call("session.focus_block", { session_id = r.sid, block_id = r.block })
    rex.client.queue("session.select", { session_id = r.sid, window_id = r.window })
  end }
rex.bind("ctrl+b>a", "pick_agent")

-- prefix+space / backspace: cycle the tab's panes through columns -> rows -> main-left, then rotate the order
local LAYOUTS = { "columns", "rows", "main_left" }
local layout_at = {}   -- window_id -> step
local function tiled_blocks(w)
  local out = {}
  local function walk(n)
    if n.block_id then out[#out + 1] = { id = n.block_id, x = n.rect[1], y = n.rect[2] }; return end
    if n.split then walk(n.split.before); walk(n.split.after) end
  end
  for _, layer in ipairs(w.layers or {}) do if layer.kind == "tiled" then walk(layer.layout) end end
  table.sort(out, function(a, b) return a.y < b.y or (a.y == b.y and a.x < b.x) end)
  local ids = {}
  for i, b in ipairs(out) do ids[i] = b.id end
  return ids
end
local function cycle_layout(ctx, step)
  local w = window_of(ctx)
  local ids = w and tiled_blocks(w) or {}
  local n = #ids
  if n < 2 then return end
  local k = (layout_at[w.window_id] or 0) + step
  layout_at[w.window_id] = k
  local shape = LAYOUTS[(k - 1) % #LAYOUTS + 1]
  local rot = math.floor((k - 1) / #LAYOUTS) % n   -- each full round moves the next pane into the first slot
  local order = {}
  for i = 1, n do order[i] = ids[(i - 1 + rot) % n + 1] end
  for i = 2, n do
    local dir = (shape == "rows" or (shape == "main_left" and i > 2)) and "vertical" or "horizontal"
    local ratio = (shape == "main_left" and i == 2) and 0.5 or 1 / (n - i + 2)   -- equal sizes
    if shape == "main_left" and i > 2 then ratio = 1 / (n - i + 2) end
    rex.session.move_block{ session_id = ctx.session_id, block_id = order[i], anchor_block_id = order[i - 1],
      direction = dir, side = "after", ratio = ratio }
  end
  rex.session.focus_block{ session_id = ctx.session_id, block_id = ctx.block_id }
end
rex.action{ name = "layout_next", title = "Next Layout", run = function(ctx) cycle_layout(ctx, 1) end }
rex.action{ name = "layout_prev", title = "Previous Layout", run = function(ctx) cycle_layout(ctx, -1) end }
rex.bind("ctrl+b>space", "layout_next")
rex.bind("ctrl+b>backspace", "layout_prev")

-- ============================================================ Ghostty carry-overs (palette entries, keys)
-- type(ctx, text): text into the focused pane, as if typed
local function type_in(ctx, text) rex.block.call("com.superlogical.terminal", "write", { block_id = ctx.block_id, data = text }) end
rex.action{ name = "email_polish", title = "! Email: Polish", category = "Dotfiles",
  description = "Polish the active Neovim markdown buffer in place via the email agent (<leader>mdr).",
  run = function(ctx) type_in(ctx, "\27:EmailPolish\r") end }
rex.action{ name = "email_draft", title = "! Email: Copy to Clipboard", category = "Dotfiles",
  description = "Build email HTML/.eml and copy to clipboard from the active Neovim buffer (<leader>mde).",
  run = function(ctx) type_in(ctx, "\27:EmailDraft\r") end }
rex.action{ name = "close_spaces", title = "! Close Spaces", category = "Dotfiles",
  description = "Close the Rex sessions listed in CLOSE_SPACES.", run = function(ctx) type_in(ctx, "close_spaces\n") end }
rex.action{ name = "refresh_aerospace", title = "! Refresh AeroSpace", category = "Dotfiles",
  description = "Kill and reopen AeroSpace so all windows fall back into place.", run = function(ctx) type_in(ctx, "refresh_aerospace\n") end }
-- cmd+shift+j: scrollback to a file, its path typed into the pane; cmd+shift+o: screen to a file, opened
rex.action{ name = "scrollback_file_paste", title = "Scrollback to File (paste path)",
  run = function(ctx)
    local f = os.tmpname() .. ".txt"
    rex.exec({ "/bin/sh", "-c", 'rex capture -s "$1" -b "$2" --unwrap --trim > "$3"', "sh", ctx.session_id, ctx.block_id, f },
      { env = { PATH = ENV.env.PATH .. ":" .. HOME .. "/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS" } })
    type_in(ctx, f)
  end }
rex.action{ name = "screen_file_open", title = "Screen to File (open)",
  run = function(ctx)
    local f = os.tmpname() .. ".txt"
    local screen = rex.block.call("com.superlogical.terminal", "format", { block_id = ctx.block_id, area = { from = { tag = "active", x = 0, y = 0 } } })
    local h = io.open(f, "w"); h:write(type(screen) == "table" and (screen.content or "") or tostring(screen or "")); h:close()
    rex.exec({ "/usr/bin/open", f })
  end }
rex.bind("shift+cmd+j", "scrollback_file_paste")
rex.bind("shift+cmd+o", "screen_file_open")

-- ============================================================ ssh hosts (~/external/rex/ssh-hosts.toml, rex/rexssh.py)
-- prefix+s: pick a host; Rex session HOST runs its ssh, then types its `send` lines after login
rex.action{ name = "ssh_host", title = "SSH Host…",
  run = function(ctx)
    local ok, list = sh({ DOT .. "/rex/rexssh.py", "--list" })
    local items = {}
    for h in list:gmatch("[^\n]+") do items[#items + 1] = h end
    if #items == 0 then return rex.ui.input{ title = "No hosts: add [NAME] ssh = … to ~/external/rex/ssh-hosts.toml" } end
    local host = rex.ui.pick{ title = "SSH host", items = items }
    if host then bg({ DOT .. "/rex/rexssh.py", host, "--client", ctx.client_id or "" }) end
  end }
rex.bind("ctrl+b>s", "ssh_host")

-- prefix+P: pick any listening TCP port across all Rex sessions (dev servers, etc.) and open http://localhost:<port>
rex.action{
  name = "open_listening_port",
  title = "Open Listening Port…",
  category = "Dotfiles",
  description = "List TCP ports listening in any Rex terminal pane and open in browser.",
  run = function()
    local items, by_label = {}, {}
    for _, s in ipairs((rex.call("session.list") or {}).sessions or {}) do
      local view = rex.call("session.view", { session_id = s.session_id })
      for _, w in ipairs((view and view.windows) or {}) do
        for _, layer in ipairs(w.layers or {}) do
          for _, b in ipairs(layer.blocks or {}) do
            if b.creator_name == TERM then
              local r = rex.call("block.method", { session_id = s.session_id, block_id = b.block_id, method = "ports", args = {} })
              r = r and (r.result or r)
              for _, p in ipairs((r and r.ports) or {}) do
                local port = p.port or (p.address and p.address:match(":(%d+)$"))
                if port then
                  local proc = (p.process and (p.process.name or p.process.argv0)) or p.process_name or "server"
                  local label = string.format(":%s  %s  (%s / %s)", tostring(port), proc, s.label or "?", w.label or "?")
                  if not by_label[label] then
                    by_label[label] = "http://localhost:" .. tostring(port)
                    items[#items + 1] = label
                  end
                end
              end
            end
          end
        end
      end
    end
    if #items == 0 then
      rex.ui.input{ title = "No listening TCP ports found in any Rex pane" }
      return
    end
    local pick = rex.ui.pick{ title = "Open listening port", items = items }
    if pick and by_label[pick] then
      rex.exec.start({ "/usr/bin/open", by_label[pick] }, { detach = true })
    end
  end,
}
rex.bind("ctrl+b>shift+p", "open_listening_port")

-- stop the removed REMOTE grouping watcher if it is still running (a reload alone leaves it alive)
rex.exec.start({ "/bin/sh", "-c", 'p="$HOME/Library/Caches/dotfiles/rex-group.pid"; '
  .. '[ -s "$p" ] && kill "$(cat "$p")" 2>/dev/null; rm -f "$p"' }, { detach = true })

-- event scripts that listen to every session (rex.on only works under `rex do`, never in this file);
-- each is restarted on every config load to pick up changes.
-- pid file, not pkill -f: a pattern would also kill any shell whose command line mentions the script
--   tabs.lua: tab numbers + folder labels
for _, name in ipairs({ "tabs" }) do
  rex.exec.start({ "/bin/sh", "-c", 'p="$HOME/Library/Caches/dotfiles/rex-$1.pid"; mkdir -p "${p%/*}"; '
    .. '[ -s "$p" ] && kill "$(cat "$p")" 2>/dev/null; echo $$ > "$p"; exec rex do --all "$2"', "sh", name, DOT .. "/rex/" .. name .. ".lua" },
    { detach = true, env = { PATH = ENV.env.PATH .. ":" .. HOME .. "/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS" } })
end

-- ============================================================ resume after a restart
-- Claude Code, Codex, OpenCode… come back on their own (built-in rules; `rex config check` lists them).
-- nvim: a bare `nvim` comes back too, and nvim/lua/user/session.lua restores that worktree's session.
-- `nvim file` is not resumed (detect rules match the command line word for word).
rex.set("resume.trust.nvim", { command = { "nvim" }, detect = true })

-- ============================================================ resize mode (prefix+r)
rex.mode("resize", { exclusive = true })
rex.bind("ctrl+b>r", "client.mode.enter", { name = "resize" })

rex.bind("resize/h", "pane.resize", { direction = "left" })
rex.bind("resize/j", "pane.resize", { direction = "down" })
rex.bind("resize/k", "pane.resize", { direction = "up" })
rex.bind("resize/l", "pane.resize", { direction = "right" })
rex.bind("resize/left", "pane.resize", { direction = "left" })
rex.bind("resize/down", "pane.resize", { direction = "down" })
rex.bind("resize/up", "pane.resize", { direction = "up" })
rex.bind("resize/right", "pane.resize", { direction = "right" })
rex.bind("resize/shift+h", "pane.resize", { direction = "left",  amount = 15 })
rex.bind("resize/shift+j", "pane.resize", { direction = "down",  amount = 15 })
rex.bind("resize/shift+k", "pane.resize", { direction = "up",    amount = 15 })
rex.bind("resize/shift+l", "pane.resize", { direction = "right", amount = 15 })
rex.bind("resize/escape", "client.mode.exit")
rex.bind("resize/enter", "client.mode.exit")
