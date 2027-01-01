-- ~/.config/rex/init.lua  (tracked at ~/.dotfiles/rex/init.lua; ./setup.sh links it)
-- Leader is ctrl+b. prefix+w = session picker (warm wide fzf popup, used today first, else fixed order, tab counts, ^d close/dismiss),
-- prefix+n = new session popup (rex/pick.sh --newprompt: readline keys, suggestions, ~/jira/<date> default, Twigly worktrees), prefix+, / . / $ = rename tab / pane / session.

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

local note_visit -- set below (visits)

local function vim_nav(dir)
  return function(ctx)
    if editor_owns_pane() then
      return false -- not handled: let ctrl+h/j/k/l reach the editor
    end
    pcall(note_visit, ctx)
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
-- bound below, after action{} (prefix+l is "last tab", ctrl+l navigates right)

-- ============================================================ splits
-- Bound below next to the warm shell pool (prefix+- / " stacked, prefix+| / % side by side).

-- ============================================================ visits (prefix+l / prefix+L / prefix+A, "used today" in prefix+w)
-- Every key/palette action first notes the session + tab + pane it was pressed in; `rex do` / `rex focus` by an agent never counts.
-- Rex's own focus_history is not used: it is per user, so agents' focus changes end up in it.
local H = dofile(os.getenv("HOME") .. "/.dotfiles/rex/history.lua")
local VISITS = os.getenv("HOME") .. "/Library/Caches/dotfiles/session-visits.txt"   -- "id<TAB>day last used", survives a config reload
local session_visits, tab_visits = {}, {}   -- tab_visits per session
local PANE_VISITS = os.getenv("HOME") .. "/Library/Caches/dotfiles/pane-visits.txt"   -- block ids, newest first (prefix+A)
local pane_visits = {}
do
  local f = io.open(PANE_VISITS)
  if f then for id in f:lines() do pane_visits[#pane_visits + 1] = id end f:close() end
end
local visit_day = {}   -- session id -> H.today() of the last visit
do
  local f = io.open(VISITS)
  if f then
    for line in f:lines() do
      local id, day = line:match("^([^\t]+)\t?(.*)$")
      if id then session_visits[#session_visits + 1] = id; visit_day[id] = day end
    end
    f:close()
  end
end

local function current_window_id(ctx)
  local d = rex.session.describe_block{ block_id = ctx.block_id }
  return d and d.block and d.block.window_id
end

-- live session ids, without the dropdown
local function live_sessions()
  local set = {}
  for _, s in ipairs((rex.call("session.list") or {}).sessions or {}) do
    if s.label ~= "quick-terminal" then set[s.session_id] = true end
  end
  return set
end

local function note_session(sid)
  local today = H.today()
  if not H.note(session_visits, sid) and visit_day[sid] == today then return end
  visit_day[sid] = today
  local f = io.open(VISITS, "w")
  if not f then return end
  for _, id in ipairs(session_visits) do f:write(id, "\t", visit_day[id] or "", "\n") end
  f:close()
end

local function note_pane(id)
  if not H.note(pane_visits, id) then return end
  local f = io.open(PANE_VISITS, "w")
  if f then f:write(table.concat(pane_visits, "\n"), "\n") f:close() end
end

function note_visit(ctx)
  local sid = ctx.session_id
  if not sid or ctx.origin == "api" or ctx.origin == "cli" or ctx.origin == "script" then return end
  if (session_visits[1] ~= sid or visit_day[sid] ~= H.today()) and live_sessions()[sid] then note_session(sid) end
  note_pane(ctx.block_id)
  tab_visits[sid] = tab_visits[sid] or {}
  H.note(tab_visits[sid], ctx.block_id and current_window_id(ctx))
end

-- action{...} = rex.action that notes the visit first: use it for every action in this file
local function action(def)
  local run = def.run
  def.run = function(ctx, ...) pcall(note_visit, ctx); return run(ctx, ...) end
  return rex.action(def)
end

for key, def in pairs({ h = { "left" }, j = { "down" }, k = { "up" }, o = { "next" } }) do
  local dir = def[1]
  action{ name = "focus_" .. dir, title = "Focus Pane " .. dir .. " (noted for prefix+A)", run = function()
    if dir == "next" then rex.client.queue("pane.focus_next")
    else rex.client.queue("pane.focus", { direction = dir, wrap = false }) end
  end }
  rex.bind("ctrl+b>" .. key, "focus_" .. dir)
end

-- ============================================================ tabs / windows
action{ name = "tab_new", title = "New Tab (noted for prefix+l)", run = function() rex.client.queue("client.tab.new") end }
action{ name = "tab_previous", title = "Previous Tab (noted for prefix+l)", run = function() rex.client.queue("client.tab.previous") end }
rex.bind("ctrl+b>c", "tab_new")
rex.bind("ctrl+b>t", "tab_new")
rex.bind("ctrl+b>p", "tab_previous")
rex.bind("ctrl+b>,", "client.tab.rename")              -- ,
rex.bind("ctrl+b>shift+7", "client.tab.close")         -- & (kill window)
rex.bind("ctrl+b>shift+.", "client.tab.move.forward")  -- > (swap/move right)
rex.bind("ctrl+b>shift+,", "client.tab.move.backward") -- < (swap/move left)
-- Jump to the Nth tab in the *current* session (matching rex/tabs.lua's 1..N numbering;
-- `client.tab.goto` indexes across all sessions in vertical sidebar mode).
for i = 1, 9 do
  local name = "session_tab_" .. i
  action{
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
action{
  name  = "last_tab",
  title = "Last Tab / Window",
  run   = function(ctx)
    local here = current_window_id(ctx)
    local view = rex.session.view{ session_id = ctx.session_id }
    local alive, near, prev = {}, nil, nil
    for _, w in ipairs(view and view.windows or {}) do
      alive[w.window_id] = true
      if w.window_id == here then near = prev end
      prev = w.window_id
    end
    local to = H.last(tab_visits[ctx.session_id] or {}, here, alive) or near or (prev ~= here and prev)
    if not to then return end
    tab_visits[ctx.session_id] = tab_visits[ctx.session_id] or {}
    H.note(tab_visits[ctx.session_id], to)
    rex.client.queue("session.select", { session_id = ctx.session_id, window_id = to })
  end,
}

action{
  name  = "last_workspace",
  title = "Last Workspace / Session",
  run   = function(ctx)
    local to = H.last(session_visits, ctx.session_id, live_sessions())
    if not to then return rex.client.queue("client.navigate.back") end
    note_session(to)
    rex.client.queue("session.select", { session_id = to })
  end,
}

-- prefix+A: the agent pane you were in last, any session; again flips back. None visited yet: one in this session, else any.
local agent_records = dofile(os.getenv("HOME") .. "/.dotfiles/rex/agent_pane.lua")
action{
  name  = "last_agent",
  title = "Last Agent Pane",
  run   = function(ctx)
    local where, order = {}, {}   -- block id -> { session, window }
    for sid in pairs(live_sessions()) do
      rex.call("session.attach", { session_id = sid }) -- else panes of other sessions can't be read
      for _, b in ipairs((rex.call("session.list_blocks", { session_id = sid }) or {}).blocks or {}) do
        if b.placement == "placed" then
          where[b.block_id] = { sid, b.window_id }
          table.insert(order, sid == ctx.session_id and 1 or #order + 1, b.block_id)
        end
      end
    end
    local alive = setmetatable({}, { __index = function(_, id)   -- asked newest first, so usually one or two panes are looked at
      return where[id] and agent_records(where[id][1], id) ~= nil
    end })
    local to = H.last(pane_visits, ctx.block_id, alive) or H.last(order, ctx.block_id, alive)
    if not to then return end
    note_session(where[to][1])
    note_pane(to)
    rex.client.queue("session.select", { session_id = where[to][1], window_id = where[to][2] })
    rex.call("session.focus_block", { session_id = where[to][1], block_id = to })
  end,
}

rex.bind("ctrl+b>l", "last_tab")
rex.bind("ctrl+b>shift+l", "last_workspace")
rex.bind("ctrl+b>shift+a", "last_agent")

-- ============================================================ panes
rex.bind("ctrl+b>z", "pane.zoom")
rex.bind("ctrl+b>shift+1", "pane.move_to_new_tab") -- ! break pane
rex.bind("ctrl+b>x", "pane.close")
rex.bind("ctrl+b>u", "session.undo_close")         -- undo last closed pane/tab/session

-- ============================================================ sessions: picker, new, rename
-- Actions only ask / pick, then hand slow work to a detached command and return;
-- rex/pick.sh / rexssh.py show a new session with `rex -C CLIENT do session.select` (needs Remote Control on).
local HOME = os.getenv("HOME")
local DOT = HOME .. "/.dotfiles"
local PICK = DOT .. "/rex/pick.sh"
-- Homebrew bash directly (env bash is 3.2 here, pick.sh would start twice)
local BASH = "/opt/homebrew/bin/bash"
local f = io.open(BASH); if f then f:close() else BASH = "/usr/local/bin/bash" end
local FZF = "/opt/homebrew/bin/fzf"
local ff = io.open(FZF); if ff then ff:close() else FZF = "/usr/local/bin/fzf" end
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

-- give a pane its size before it is shown, so it draws once: the app only sizes panes it owns, i.e. those you have focused
local function presize(sid, block_id, size)
  if size then pcall(rex.call, "block.method", { session_id = sid, block_id = block_id, method = "resize", args = size }) end
end

-- new floating layer, put together while minimized (never seen half done); show it with show_layer
local function hidden_layer(sid, wid, bounds, block)
  local new = rex.call("session.new_layer", { session_id = sid, window_id = wid, bounds = { 0.5, 0.5, 0.001, 0.001 }, focus = false, layout = block })
  rex.call("session.set_layer_state", { session_id = sid, layer_id = new.layer_id, state = "minimized" })
  rex.call("session.resize_layer", { session_id = sid, layer_id = new.layer_id, bounds = bounds })
  return new.layer_id, new.block_ids[1]
end

-- to the front, visible and focused, in one change
local function show_layer(sid, layer_id) rex.call("session.set_layer_state", { session_id = sid, layer_id = layer_id, state = "normal", focus = true }) end

-- Place a detached block into a new floating layer (Rex requires an anchor block to move beside)
local function attach_floating(sid, wid, block_id, bounds, label)
  local layer, slot = hidden_layer(sid, wid, bounds, rex.layout.block{ flavor = TERM_SHELL, label = "slot",
    options = { command = { "/bin/sleep", "10" }, shell = "none", exit = { on_completion = true } } })
  rex.call("session.move_block", { session_id = sid, block_id = block_id, anchor_block_id = slot, direction = "vertical" })
  rex.call("block.close", { session_id = sid, block_id = slot })
  rex.call("session.set_block_label", { session_id = sid, block_id = block_id, label = label })
  show_layer(sid, layer)
end

-- A program started without a shell shows up as "login"; a shell there means it died (a Rex restart brings warm panes back as plain shells)
local function only_a_shell(sid, block_id)
  local r = rex.call("block.method", { session_id = sid, block_id = block_id, method = "process", args = {} })
  local p = r and (r.result or r)
  local name = p and p.foreground and (p.foreground.name or ""):lower() or ""
  return name == "zsh" or name == "bash"
end

-- Warm detached fzf popup helper (at most 1 per kind per session, lazy on first use; refreshes live over Unix socket on attach)
local FZF_SOCK_DIR = HOME .. "/Library/Caches/dotfiles/fzf"
local fzf_seq = 0

-- checksum of a popup's command + pick.sh's size + popup.fzfrc's text: a warm pane from an older config or script, or another client, is closed, not shown
local function argv_print(argv_fn)
  local h, size, look = 7, 0, ""
  local f = io.open(PICK)
  if f then size = f:seek("end"); f:close() end
  f = io.open(DOT .. "/rex/popup.fzfrc")
  if f then look = f:read("*a"); f:close() end
  for c in (table.concat(argv_fn(""), "\n") .. size .. look):gmatch(".") do h = (h * 31 + c:byte()) % 1000000007 end
  return string.format("%d", h)
end

local popup_state = {} -- block id -> { sock, text = the rows it shows }, for refreshing an open popup

local function fzf_post(sock, actions)
  rex.exec.start({ "/usr/bin/curl", "-sS", "--unix-socket", sock, "-XPOST", "http://localhost", "-d", actions }, { detach = true, env = ENV.env })
end

local function new_sock(kind, argv_fn)
  fzf_seq = fzf_seq + 1
  local tag = argv_print(argv_fn) .. "-" .. tostring(os.time()) .. "-" .. tostring(fzf_seq)
  return FZF_SOCK_DIR .. "/" .. kind .. "-" .. tag .. ".sock", tag
end

local function fzf_block(label, argv) return { flavor = TERM_SHELL, label = label, options = { command = argv, shell = "none", exit = { on_completion = true } } } end

local function warm_fzf_spawn(sid, kind, argv_fn, size)
  local sock, tag = new_sock(kind, argv_fn)
  local b = fzf_block(kind .. "@" .. tag, argv_fn(sock))
  b.session_id = sid
  presize(sid, rex.call("session.new_block", b).block_id, size)
end

-- show a popup on top, from the warm pane when there is one
local function warm_fzf_popup(sid, wid, kind, label, bounds, size, argv_fn, reload_action, text)
  local warm_id, warm_tag = nil, nil
  local pat, print = "^" .. kind .. "@(.+)$", argv_print(argv_fn) .. "-"
  for _, b in ipairs((rex.call("session.list_blocks", { session_id = sid }) or {}).blocks or {}) do
    local tag = b.placement == "detached" and (b.label or ""):match(pat)
    if tag then
      if not warm_id and tag:sub(1, #print) == print and not only_a_shell(sid, b.block_id) then warm_id, warm_tag = b.block_id, tag
      else rex.call("block.close", { session_id = sid, block_id = b.block_id }) end
    end
  end
  if warm_id then
    local sock = FZF_SOCK_DIR .. "/" .. kind .. "-" .. warm_tag .. ".sock"
    fzf_post(sock, reload_action)
    presize(sid, warm_id, size)
    attach_floating(sid, wid, warm_id, bounds, label)
    popup_state[warm_id] = { sock = sock, text = text }
  else
    local sock = new_sock(kind, argv_fn)
    local layer, id = hidden_layer(sid, wid, bounds, rex.layout.block(fzf_block(label, argv_fn(sock))))
    presize(sid, id, size)
    show_layer(sid, layer)
    popup_state[id] = { sock = sock, text = text }
  end
  warm_fzf_spawn(sid, kind, argv_fn, size)
end

-- draw a popup behind the one in use, same place and size: tab then only brings it to the front
local function popup_behind(sid, wid, kind, label, bounds, size, argv_fn, text)
  local sock = new_sock(kind, argv_fn)
  local layer, id = hidden_layer(sid, wid, bounds, rex.layout.block(fzf_block(label, argv_fn(sock))))
  presize(sid, id, size)
  rex.call("session.lower_layer", { session_id = sid, layer_id = layer })
  rex.call("session.set_layer_state", { session_id = sid, layer_id = layer, state = "normal" })
  popup_state[id] = { sock = sock, text = text }
end

-- prefix+w: pre-warmed fzf session picker. Lua writes the pre-formatted TSV (<5ms),
-- then attaches a warm detached fzf pane and reloads it over Unix socket (~2ms, zero shell/fzf cold start).
-- Order: live sessions you used today, then the other live ones (both as in Rex's sidebar, never by how recent), saved ones in sesh.toml order, then visited ~/src and ~/jira folders A-Z. No ssh hosts (prefix+s has those). ^d asks: close / dismiss / remove (rex/pick.sh ask_dismiss).
local ROWS = HOME .. "/Library/Caches/dotfiles/pick-rows.tsv"
local DISMISSED = HOME .. "/Library/Caches/dotfiles/pick-dismissed.txt"

local function dismissed_read()
  local set = {}
  local f = io.open(DISMISSED)
  if not f then return set end
  for line in f:lines() do
    if line ~= "" then set[line] = true end
  end
  f:close()
  return set
end

-- ~/src/<repo>/sub -> ~/src/<repo> (same for ~/.dotfiles, ~/jira/<name>), home shown as ~
local function short_folder(p)
  if p == HOME then return "~" end
  if p:sub(1, #HOME + 1) == HOME .. "/" then p = "~" .. p:sub(#HOME + 1) end
  if p:sub(1, 12) == "~/.dotfiles/" then return "~/.dotfiles" end
  return p:match("^~/src/[^/]+") or p:match("^~/jira/[^/]+") or p
end

-- where a live session without a saved row is: its active tab's focused pane
local function live_folder(sid)
  rex.call("session.attach", { session_id = sid }) -- else its panes can't be read
  local view = rex.call("session.view", { session_id = sid })
  for _, w in ipairs(view and view.windows or {}) do
    if w.window_id == view.active_window_id and w.focused_block_id then
      local ok, r = pcall(rex.call, "block.method", { session_id = sid, block_id = w.focused_block_id, method = "process", args = {} })
      r = ok and r and (r.result or r)
      local cwd = r and ((r.foreground and r.foreground.cwd) or (r.child and r.child.cwd))
      return cwd and short_folder((cwd:gsub("(.)/+$", "%1"))) or ""
    end
  end
  return ""
end

-- characters shown: no colours, UTF-8 counted once, ⏳ is two wide
local function shown_width(t)
  t = t:gsub("\27%[[%d;]*m", ""):gsub("⏳", "xx")
  return #(t:gsub("[\128-\191]", ""))
end

-- every row reads the same: "● name  tabs  folder" (● = open now with its tab count, ○ = not open)
local function session_rows(cur_sid)
  local dismissed = dismissed_read()
  local function rgb(c) return "\27[38;2;" .. c .. "m" end
  local G, Y, O, N = rgb("158;206;106"), rgb("224;175;104"), rgb("139;147;184"), "\27[0m"
  local NAME, TABS, FOLDER = "\27[1m" .. rgb("192;202;245"), rgb("141;176;255"), rgb("169;177;214")
  local CLOSED = rgb("154;165;206") -- not open: name dimmed, not bold
  local saved, folder_of = {}, {}
  local f = io.open(ROWS)
  if not f then sh({ BASH, PICK, "--refresh" }); f = io.open(ROWS) end
  if f then
    for line in f:lines() do
      local kind, name, path, cmd, folder = line:match("^(.-)\t(.-)\t(.-)\t(.-)\t(.*)$")
      if kind == "open" or kind == "dir" then
        saved[#saved + 1] = { kind = kind, name = name, path = path, cmd = cmd, folder = folder }
        folder_of[name] = folder_of[name] or folder
      end
    end
    f:close()
  end
  local sessions = {}
  for _, s in ipairs((rex.call("session.list") or {}).sessions or {}) do
    if s.label ~= "quick-terminal" then sessions[#sessions + 1] = s end
  end
  local today = H.today()
  sessions = H.today_first(sessions, function(s) return visit_day[s.session_id] == today end)
  local rows, live = {}, { ["quick-terminal"] = true }
  for _, s in ipairs(sessions) do
    live[s.label] = true
    rex.call("session.attach", { session_id = s.session_id }) -- else its tabs can't be read
    local view = rex.call("session.view", { session_id = s.session_id })
    rows[#rows + 1] = { kind = "live", tabs = view and view.windows and #view.windows or 0, name = s.label, path = s.session_id, cmd = "", here = s.session_id == cur_sid,
      folder = folder_of[s.label] or live_folder(s.session_id) }
  end
  for _, r in ipairs(saved) do
    if not live[r.name] and not dismissed[r.kind .. "\t" .. (r.kind == "dir" and r.path or r.name)] then rows[#rows + 1] = r end
  end
  local name_w, folder_w, lines = 0, 0, {}
  for _, r in ipairs(rows) do
    name_w, folder_w = math.max(name_w, shown_width(r.name)), math.max(folder_w, shown_width(r.folder))
  end
  for _, r in ipairs(rows) do
    local tabs = r.kind == "live" and tostring(r.tabs or 0) or ""
    lines[#lines + 1] = table.concat({ r.kind, r.name, r.path, r.cmd,
      (r.kind == "live" and G .. "●" or O .. "○") .. N .. "  " .. (r.kind == "live" and NAME or CLOSED) .. r.name .. N .. (" "):rep(name_w - shown_width(r.name) + 2)
        .. TABS .. (" "):rep(2 - #tabs) .. tabs .. "   " .. FOLDER .. r.folder .. N
        .. (r.here and (" "):rep(folder_w - shown_width(r.folder) + 2) .. Y .. "here" .. N or "") }, "\t")
  end
  return lines
end

-- the window in characters, worked out from one tiled pane (the one in use, unless that is a popup)
local function window_size(ctx)
  local id, rect
  local function walk(n)
    if not n then return end
    if n.block_id and n.rect and (not id or n.block_id == ctx.block_id) then id, rect = n.block_id, n.rect end
    if n.split then walk(n.split.before); walk(n.split.after) end
  end
  for _, layer in ipairs((window_of(ctx) or {}).layers or {}) do if layer.kind == "tiled" then walk(layer.layout) end end
  local sz = id and rex.call("block.method", { session_id = ctx.session_id, block_id = id, method = "size", args = {} })
  sz = sz and (sz.result or sz) or {}
  if (sz.columns or 0) <= 0 or (sz.rows or 0) <= 0 or rect[3] <= 0 or rect[4] <= 0 then return 180, 50, 7, 14 end
  local px, py = sz.cell_width_px or 14, sz.cell_height_px or 28
  local scale = px > 10 and 2 or 1 -- a Retina screen reports double
  return sz.columns / rect[3], sz.rows / rect[4], px / scale, py / scale -- points per column and per row
end

-- width in points of the tab sidebar on the left (0 = none or hidden): Rex centres popups beside it, not in the whole window
local function sidebar_width()
  local _, d = sh({ "/usr/bin/defaults", "read", "com.superlogical.rex" })
  local function v(key) return d:match('"Workspace%.' .. key .. '" = "?([%w.]+)') end
  if v("tabStyle") ~= "vertical" or v("sidebarPosition") == "right" or v("sidebarCollapsed") == "1" then return 0 end
  return tonumber(v("sidebarWidth")) or 0
end

-- the Rex window in points, for popups of whole rows and columns: measured in the background (~80 ms), so a popup uses the last answer
local WINDOW_FILE = HOME .. "/Library/Caches/dotfiles/rex-window.txt"
local WINDOW_SH = [[osascript -l JavaScript -e 'ObjC.import("CoreGraphics"); const w = ObjC.deepUnwrap(ObjC.castRefToObject($.CGWindowListCopyWindowInfo(1, 0))).find(w => w.kCGWindowOwnerName == "Rex" && w.kCGWindowLayer == 0 && w.kCGWindowBounds.Height > 200); w ? w.kCGWindowBounds.Width + " " + w.kCGWindowBounds.Height : ""' > "$1.$$" && mv -f "$1.$$" "$1"]]
local TOP_BAR, SIDE_INSET = 48, 8 -- window points outside the pane area: title + tab bar; the edges left and right (both measured)
local PANE_PAD = 3 -- Rex pane padding in points, each side (setup.sh REX_SETTINGS terminalPaddingX/Y)
local function window_points()
  local argv = { "/bin/sh", "-c", WINDOW_SH, "sh", WINDOW_FILE }
  local function read()
    local f = io.open(WINDOW_FILE)
    local w, h = (f and f:read("*l") or ""):match("^(%d+) (%d+)$")
    if f then f:close() end
    return tonumber(w), tonumber(h)
  end
  local w, h = read()
  if w then rex.exec.start(argv, { detach = true, env = ENV.env }) else sh(argv); w, h = read() end
  return w, h
end

-- popup in the middle of the app window, big enough for COLS x ROWS of list; past 90% / 84% of the window it stops growing and fzf scrolls.
-- Always a whole number of cells plus the pane padding: a part row or column would be a strip the glass image can't reach.
-- Returns the bounds and the terminal size they give.
local function fit_bounds(ctx, cols, rows)
  local win_cols, win_rows, col_pt, row_pt = window_size(ctx)
  local side = sidebar_width()
  local w, h = window_points()
  local area_w = w and w - SIDE_INSET - side or win_cols * col_pt
  local area_h = h and h - TOP_BAR or win_rows * row_pt
  local nc = math.min(cols + 12, math.floor((area_w * 0.90 - 2 * PANE_PAD) / col_pt)) -- popup.fzfrc: margin, padding, pointer columns
  local nr = math.min(rows + 8, math.floor((area_h * 0.84 - 2 * PANE_PAD) / row_pt)) -- margin, title + blank, prompt, list line, footer
  local wf, hf = (nc * col_pt + 2 * PANE_PAD + 0.3) / area_w, (nr * row_pt + 2 * PANE_PAD + 0.3) / area_h
  local left = (1 - wf) / 2 - side / 2 / area_w
  return { math.max(left, 0), (1 - hf) / 2, wf, hf }, { columns = nc, rows = nr }
end

-- The one list popup behind prefix+w and prefix+a: same keys, look, place and size rule. A new list = an entry in POPUPS (list_popup).
-- Rows are "KIND<tab>A<tab>B<tab>C<tab>SHOWN"; what ⏎ does per KIND is the `case` below. Empty query: list order; typing: best match first.
-- tab / shift+tab bring the next / previous popup of TAB_ORDER to the front (its action, told the client and the popup you came from: open_popup); popups.lua closes all three when they lose focus.
-- args: $1=fzf $2=menu_tsv $3=client $4=bash $5=pick_sh $6=rex_dir $7=header $8=1 when ^d dismisses $9=action for tab $10=for shift+tab $11=sock $12=title $13=1 when rows are two lines (they end in NUL), with a blank line between
local MENU_SH = [[
fzf="$1"; menu="$2"; client="$3"; bash="$4"; pick_sh="$5"; rex_dir="$6"; header="$7"; dismiss="$8"; next="$9"; prev="${10}"; sock="${11:-}"; title="${12}"; read0="${13}"
PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:$rex_dir"
export client next prev
# HUP ignored: this popup is closed while the switch is still running
set -- --bind "btab:execute-silent((trap '' HUP; exec rex do \"\$prev\" client=\"\$client\" from=\"\$REX_BLOCK\") >/dev/null 2>&1 &)" \
  --bind "tab:execute-silent((trap '' HUP; exec rex do \"\$next\" client=\"\$client\" from=\"\$REX_BLOCK\") >/dev/null 2>&1 &)"
# esc closes all three at once (abort only if that failed)
set -- "$@" --bind "esc,ctrl-c,ctrl-g,ctrl-q:execute-silent(rex do close_popups)+abort"
[ -z "$read0" ] || set -- "$@" --read0 --gap=1 --gap-line=' '
# title on top (none when Rex's pane header names the popup), then the glass behind; again on resize, when a warm pane is shown
prow=1
[ -z "$title" ] || { prow=3; set -- "$@" --header="$title"$'\n '; }
set -- "$@" --bind "start,load,resize:execute-silent('$bash' '${pick_sh%/*}/popup-bg.sh' $prow)"
[ -z "$dismiss" ] || set -- "$@" --bind "ctrl-d:execute('$bash' '$pick_sh' --dismiss {1} {2} {3} '$menu')+reload(cat '$menu')+execute-silent('$bash' '${pick_sh%/*}/popup-bg.sh' $prow)"
if [ -n "$sock" ]; then
  mkdir -p -m 700 "${sock%/*}" 2>/dev/null || true
  rm -f "$sock"
  trap 'rm -f "$sock"' EXIT
  set -- "$@" --listen-unsafe="$sock"
fi
[ -f "$menu" ] || : >"$menu"
pick=$(FZF_DEFAULT_OPTS= FZF_DEFAULT_OPTS_FILE="${pick_sh%/*}/popup.fzfrc" "$fzf" --ansi --tiebreak=index "$@" \
  --delimiter='	' --with-nth=5 --footer="$header" \
  --bind 'ctrl-n:down,ctrl-p:up,change:first' < "$menu")
rc=$?
# the popups behind go first, else this one's end would bring one of them up
rex do close_popups keep="$REX_BLOCK" >/dev/null 2>&1
[ "$rc" = 0 ] || exit 0
# cut, not read: read merges two tabs, so an empty field would swallow the next one
col() { printf '%s\n' "$pick" | head -1 | cut -f"$1"; }
kind=$(col 1); a=$(col 2); b=$(col 3); c=$(col 4)
case "$kind" in
  live)  rex ${client:+-C "$client"} do session.select session_id="$b" >/dev/null ;;
  agent) rex ${client:+-C "$client"} do session.select session_id="$a" window_id="$c" >/dev/null && rex focus -s "$a" "$b" >/dev/null ;;
  *)     "$bash" "$pick_sh" --open "$client" "$a" "$b" "$c" ;;
esac || { printf '\nCould not open that row (any key closes)'; "$bash" -c 'read -rsn1'; }
]]

-- tab goes prefix+w -> prefix+a -> prefix+n -> prefix+w; shift+tab the other way
local TAB_ORDER = { pick_session = { "pick_agent", "new_session" }, pick_agent = { "new_session", "pick_session" }, new_session = { "pick_session", "pick_agent" } }

-- one title per popup: Rex's pane header names it; fzf draws the title only when headers are hidden (read at config load)
local _, pane_headers = sh({ "/usr/bin/defaults", "read", "com.superlogical.rex", "Workspace.paneHeaderVisibility" })
local function fzf_title(t) return (pane_headers or ""):match("never") and t or "" end

-- the popups open in this tab: window id, label -> { layer, block }
local POPUP_LABEL = { ["Open Session"] = true, ["Open Agent"] = true, ["New Session"] = true } -- same list in popups.lua
local function open_popups(ctx)
  local w, found = window_of(ctx), {}
  for _, layer in ipairs(w and w.layers or {}) do
    for _, b in ipairs(layer.kind == "floating" and layer.blocks or {}) do
      if POPUP_LABEL[b.label or ""] then found[b.label] = { layer = layer.layer_id, block = b.block_id } end
    end
  end
  return w and w.window_id, found
end

-- close_popups [keep=BLOCK]: the ones behind first, the one in front last, so none of them flashes up
action{
  name = "close_popups",
  title = "Close Session / Agent Popups",
  run = function(ctx, args)
    local _, found = open_popups(ctx)
    local front = args and args.keep or ctx.block_id
    for _, p in pairs(found) do
      if p.block ~= front then pcall(rex.call, "block.close", { session_id = ctx.session_id, block_id = p.block }) end
    end
    if not (args and args.keep) then
      for _, p in pairs(found) do
        if p.block == front then pcall(rex.call, "block.close", { session_id = ctx.session_id, block_id = p.block }) end
      end
    end
  end,
}

-- size of each popup's list, "COLS ROWS" per file; the popups all get the largest, so tab never changes the size
local function size_file(kind) return HOME .. "/Library/Caches/dotfiles/" .. (kind == "newprompt" and "new-size.txt" or "popup-size-" .. kind .. ".txt") end
local function largest_size()
  local cols, rows = 72, 6
  for _, kind in ipairs({ "sessions", "agents", "newprompt" }) do
    local f = io.open(size_file(kind))
    local c, r = (f and f:read("*l") or ""):match("^(%d+) (%d+)$")
    if f then f:close() end
    cols, rows = math.max(cols, tonumber(c) or 0), math.max(rows, tonumber(r) or 0)
  end
  return cols, rows
end

-- a list popup for prefix+w / prefix+a: {kind, title, lines, header, action, dismiss, read0 = two-line rows} -> what open_popup shows; saves its rows and size
local function list_popup(client, o)
  local kind, lines, header = o.kind, o.lines, o.header
  local menu, sep = HOME .. "/Library/Caches/dotfiles/" .. kind .. "-menu.tsv", o.read0 and "\0" or "\n"
  local text = #lines > 0 and table.concat(lines, sep) .. sep or ""
  local out = io.open(menu .. ".tmp", "w")
  if out then out:write(text); out:close(); os.rename(menu .. ".tmp", menu) end
  local cols, rows = shown_width(header), 0
  for _, l in ipairs(lines) do
    for part in l:match("[^\t]*$"):gmatch("[^\n]+") do cols, rows = math.max(cols, shown_width(part)), rows + 1 end
  end
  if o.read0 then rows = rows + math.max(#lines - 1, 0) end -- the blank lines
  out = io.open(size_file(kind), "w")
  if out then out:write(cols, " ", rows, "\n"); out:close() end
  return { kind = kind, label = o.title:match("%u.*$"), text = text, reload = "reload(cat '" .. menu .. "')",
    argv = function(sock)
      return { BASH, "-c", MENU_SH, "sh", FZF, menu, client, BASH, PICK, REX_DIR, header,
        o.dismiss and "1" or "", TAB_ORDER[o.action][1], TAB_ORDER[o.action][2], sock, fzf_title(o.title), o.read0 and "1" or "" }
    end }
end

-- action name -> its popup, built fresh: prefix+w, prefix+a (rows: rex/agents.lua), prefix+n (`pick.sh --newprompt`)
local POPUPS = {
  pick_session = { label = "Open Session", build = function(ctx, client)
    return list_popup(client, { kind = "sessions", title = "Open Session", lines = session_rows(ctx.session_id), header = "⏎ open · ⇥ agents · ^d close/remove", action = "pick_session", dismiss = true })
  end },
  pick_agent = { label = "Open Agent", build = function(_, client)
    local lines = {}
    for l in dofile(DOT .. "/rex/agents.lua"):gmatch("[^\30]+") do lines[#lines + 1] = l end
    return list_popup(client, { kind = "agents", title = "󰚩  Open Agent", lines = lines, header = "⏎ jump · ⇥ new session", action = "pick_agent", read0 = true })
  end },
  new_session = { label = "New Session", build = function(_, client)
    return { kind = "newprompt", label = "New Session", reload = "reload('" .. PICK .. "' --suggest {q})+transform-footer('" .. PICK .. "' --header)",
      argv = function(sock) return { PICK, "--newprompt", client, sock, TAB_ORDER.new_session[1], TAB_ORDER.new_session[2], fzf_title("New Session") } end }
  end },
}

-- Show popup NAME. The first one opens on top, then the other two are drawn behind it at the same size;
-- from then on tab (args.from = the popup you were in) is one layer change, and the rows refresh afterwards if they changed.
local function open_popup(ctx, args, name)
  local sid, client = ctx.session_id, args and args.client or ctx.client_id or ""
  local wid, found = open_popups(ctx)
  if not wid then return end
  local p = found[POPUPS[name].label]
  if p and not only_a_shell(sid, p.block) then
    show_layer(sid, p.layer)
    local from, st = popup_state[args and args.from or ""], popup_state[p.block]
    if from and args.from ~= p.block then fzf_post(from.sock, "clear-query+first") end -- empty again when you come back
    local new = st and POPUPS[name].build(ctx, client)
    if new and new.text ~= st.text then st.text = new.text; fzf_post(st.sock, new.reload) end
    return
  end
  if p then rex.call("block.close", { session_id = sid, block_id = p.block }); found[POPUPS[name].label] = nil end
  popup_state = next(found) and popup_state or {}
  local o = POPUPS[name].build(ctx, client)
  local bounds, size = fit_bounds(ctx, largest_size())
  warm_fzf_popup(sid, wid, o.kind, o.label, bounds, size, o.argv, o.reload, o.text)
  for other, def in pairs(POPUPS) do
    if other ~= name and not found[def.label] then
      local b = def.build(ctx, client)
      popup_behind(sid, wid, b.kind, b.label, bounds, size, b.argv, b.text)
    end
  end
  -- for next time: saved + visited folders, and the size of prefix+n's list
  rex.exec.start({ BASH, PICK, "--refresh" }, { detach = true, env = ENV.env })
  rex.exec.start({ BASH, PICK, "--new-size" }, { detach = true, env = ENV.env })
end

action{ name = "pick_session", title = "Pick Session (sesh + live)", run = function(ctx, args) open_popup(ctx, args, "pick_session") end }
-- prefix+n: fzf as a readline line editor with suggestions; empty ⏎ = ~/jira/<date>; then worktrees y/n + repos; pick.sh makes ~/jira/NAME and opens it itself
action{ name = "new_session", title = "New Named Session", run = function(ctx, args) open_popup(ctx, args, "new_session") end }
-- prefix+a: agents (panes reporting a program status, e.g. Claude) across sessions; enter jumps there
action{ name = "pick_agent", title = "Pick Agent Pane", run = function(ctx, args) open_popup(ctx, args, "pick_agent") end }

action{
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
action{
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
  if not force_detach and only_a_shell(sid, block_id) then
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
        if rpath and only_a_shell(sid, b.block_id) then
          rex.call("block.close", { session_id = sid, block_id = b.block_id })
        elseif rpath then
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
action{ name = "lazygit", title = "LazyGit", run = git_popup("ui") }
action{ name = "lazygit_hide", title = "Hide LazyGit", run = function(ctx)
  local w = window_of(ctx)
  hide_lazygit(ctx.session_id, ctx.block_id, w and w.window_id, true)
end }
rex.bind("ctrl+b>g", "lazygit")
action{ name = "git_push", title = "! Git Push", category = "Dotfiles",
  description = "git push -u the pane's repo; asks before --force-with-lease if that fails.", run = git_popup("push") }
local COPY = DOT .. "/rex/copy-path.py"

-- ============================================================ warm 1-slot shell pool (instant splits + first scratch)
-- Keeps at most 1 idle detached shell ("shell@warm", ~4 MB RSS) per session once used; replenished after each use, in that pane's folder.
local SCRATCH_BG = "#292e42" -- theme background is #1a1b26
local function pane_cwd(block_id)
  local r = rex.block.call(TERM, "process", { block_id = block_id })
  return r and ((r.foreground and r.foreground.cwd) or (r.child and r.child.cwd))
end

local function sh_quote(s) return "'" .. s:gsub("'", "'\\''") .. "'" end

-- cwd: the folder the next split will most likely want, so it needs no cd
local function new_warm_shell(sid, cwd)
  rex.call("session.new_block", {
    session_id = sid, flavor = TERM_SHELL, label = "shell@warm",
    options = { cwd = cwd, env = { REX_SCRATCH_BG = SCRATCH_BG }, exit = { on_completion = true } },
  })
end

local function warm_shell(sid, cwd)
  for _, b in ipairs((rex.call("session.list_blocks", { session_id = sid }) or {}).blocks or {}) do
    if b.placement == "detached" and b.label == "shell@warm" then return end
  end
  new_warm_shell(sid, cwd)
end

local function take_warm_shell(sid)
  local id = nil
  for _, b in ipairs((rex.call("session.list_blocks", { session_id = sid }) or {}).blocks or {}) do
    if b.placement == "detached" and b.label == "shell@warm" then
      if not id then id = b.block_id
      else rex.call("block.close", { session_id = sid, block_id = b.block_id }) end
    end
  end
  return id
end

-- Same folder: one key redraws the prompt in place (zsh/.zshrc binds it; 5098 also tints the scratch pane). Other folder: cd.
local function ready_warm_shell(block_id, cwd, scratch)
  local data
  if cwd and pane_cwd(block_id) == cwd then
    data = scratch and "\27[5098~" or "\27[5099~"
  else
    data = " cd -- " .. sh_quote(cwd or HOME) .. (scratch and "; printf '\\033]11;" .. SCRATCH_BG .. "\\007'" or "") .. "; clear\r"
  end
  rex.block.call(TERM, "write", { block_id = block_id, data = data })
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
      ready_warm_shell(id, cwd)
    else
      rex.client.queue("pane.split", { direction = pane_dir })
    end
    warm_shell(sid, cwd)
  end
end

action{ name = "split_down",  title = "Split Down (warm)",  run = fast_split("down",  "vertical") }
action{ name = "split_right", title = "Split Right (warm)", run = fast_split("right", "horizontal") }
rex.bind("ctrl+b>-", "split_down")
rex.bind("ctrl+b>shift+\\", "split_right") -- |
rex.bind("ctrl+b>shift+5", "split_right")  -- %
rex.bind("ctrl+b>shift+'", "split_down")   -- "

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

-- prefix+/: this tab's scratch terminal: a real pane across the bottom (the others shrink), lighter background, the pane's folder.
-- Again hides it, whichever pane has focus: the pane is detached, so it keeps running with nothing on screen, labelled with its tab until it is brought back.
local came_from = {} -- window_id -> the pane to focus again on hide
local SCRATCH_HEIGHT = HOME .. "/Library/Caches/dotfiles/scratch-height.txt" -- share of the tab's height when last hidden, one for every tab

local function scratch_height()
  local f = io.open(SCRATCH_HEIGHT)
  local h = f and tonumber(f:read("*l") or "")
  if f then f:close() end
  return h and h > 0.02 and h < 0.98 and h or 0.2
end

-- put a detached block across the whole bottom of the tab, under every other pane
local function dock_bottom(sid, w, block_id, height)
  local root
  for _, layer in ipairs(w.layers or {}) do if layer.kind == "tiled" then root = layer.layout end end
  local anchor = root.block_id
  if root.split then -- a detached block can only go beside a block, so make a slot under the whole layout and swap it in
    local new = assert(rex.session.new_split{ session_id = sid, anchor_id = root.split.split_id, direction = "vertical", side = "after", ratio = 1 - height, focus = false,
      layout = rex.layout.block{ flavor = TERM_SHELL, label = "slot",
        options = { command = { "/bin/sleep", "10" }, shell = "none", exit = { on_completion = true } } } })
    anchor = new.block_ids[1]
  end
  assert(rex.call("session.move_block", { session_id = sid, block_id = block_id, anchor_block_id = anchor, direction = "vertical", side = "after",
    ratio = root.split and 0.5 or 1 - height }))
  if root.split then rex.call("block.close", { session_id = sid, block_id = anchor }) end
  rex.call("session.set_block_label", { session_id = sid, block_id = block_id, label = "scratch" })
  rex.call("session.focus_block", { session_id = sid, block_id = block_id })
end

action{ name = "scratch", title = "Toggle Scratch Terminal", run = function(ctx)
  local sid, w = ctx.session_id, window_of(ctx)
  if not w then return end
  local function call(method, args) args.session_id = sid; return assert(rex.call(method, args)) end
  for _, layer in ipairs(w.layers or {}) do
    for _, b in ipairs(layer.blocks or {}) do
      if b.label == "scratch" then
        local zoomed = w.tiled_zoomed_block_id
        if zoomed and zoomed ~= b.block_id then -- covered by a zoomed pane: show it
          came_from[w.window_id] = w.focused_block_id
          call("session.focus_block", { block_id = b.block_id })
        elseif layer.kind == "floating" or #layer.blocks > 1 then -- the tab's only pane stays: hiding it would close the tab
          local _, rect = tiled_rect({ windows = { w } }, b.block_id)
          if rect and rect[3] == 1 and rect[4] < 1 then -- still across the bottom (not moved by a layout change)
            local f = io.open(SCRATCH_HEIGHT, "w")
            if f then f:write(rect[4], "\n") f:close() end
          end
          call("session.set_block_label", { block_id = b.block_id, label = "scratch@" .. w.window_id })
          call("session.detach_block", { block_id = b.block_id })
          local back = w.focused_block_id == b.block_id and came_from[w.window_id] or w.focused_block_id -- hidden from another pane: stay there
          if back ~= b.block_id then rex.call("session.focus_block", { session_id = sid, block_id = back }) end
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
  local height = scratch_height()
  if hidden then return dock_bottom(sid, w, hidden, height) end

  local cwd = pane_cwd(ctx.block_id)
  local id = take_warm_shell(sid)
  if not id then
    id = call("session.new_block", { flavor = TERM_SHELL, label = "scratch", options = { cwd = cwd, env = { REX_SCRATCH_BG = SCRATCH_BG }, exit = { on_completion = true } } }).block_id
  end
  dock_bottom(sid, w, id, height)
  ready_warm_shell(id, cwd, true)
  warm_shell(sid, cwd)
end }
rex.bind("ctrl+b>/", "scratch")

-- prefix+f hint paths/URLs/ids on screen (letters copy, shift+letter pastes); prefix+y copy last output;
-- prefix+F fzf over scrollback (enter copy, ^o paste); prefix+e scrollback in nvim
-- prefix+f: gather the pane's context here (in-process calls, ~1 ms each), write it to one cache file (the screen
-- text is too big for env), open the float running `copy-path.py overlay` (it reads + deletes the file).
-- The stamp file's mtime is the key-press time: the overlay logs ms=<stamp -> first draw>.
local COPY_CTX = HOME .. "/Library/Caches/dotfiles/copy-path.ctx.json"
local COPY_STAMP = HOME .. "/Library/Caches/dotfiles/copy-path.stamp"

action{ name = "copy_path", title = "Copy Path (hints)", run = function(ctx)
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
action{ name = "copy_output", title = "Copy Last Command Output", run = function(ctx) bg({ COPY, "copy-output", ctx.session_id, ctx.block_id }) end }
action{ name = "grab_scrollback", title = "Grab from Scrollback (fzf)",
  run = function(ctx)
    -- over the pane itself (the other panes stay as they are); a pane too small for fzf gets the 88% popup
    local wid, rect = tiled_rect(assert(rex.session.view{ session_id = ctx.session_id }), ctx.block_id)
    local size = rex.block.call(TERM, "size", { block_id = ctx.block_id })
    local fits = wid and size and size.columns >= 20 and size.rows >= 8
    popup(ctx, "grab", { COPY, "grab", ctx.session_id, ctx.block_id }, fits and rect or nil)
  end }
action{ name = "edit_scrollback", title = "Edit Scrollback in nvim",
  run = function(ctx)
    popup(ctx, "scrollback", { "/bin/bash", "-c",
      'f=$(mktemp -t scrollback).txt && rex capture -s "$1" -b "$2" --unwrap --trim > "$f" && exec nvim + "$f"',
      "scrollback", ctx.session_id, ctx.block_id })
  end }
rex.bind("ctrl+b>f", "copy_path")
rex.bind("ctrl+b>y", "copy_output")
rex.bind("ctrl+b>shift+f", "grab_scrollback")
rex.bind("ctrl+b>e", "edit_scrollback")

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
action{ name = "layout_next", title = "Next Layout", run = function(ctx) cycle_layout(ctx, 1) end }
action{ name = "layout_prev", title = "Previous Layout", run = function(ctx) cycle_layout(ctx, -1) end }
rex.bind("ctrl+b>space", "layout_next")
rex.bind("ctrl+b>backspace", "layout_prev")

-- ============================================================ Ghostty carry-overs (palette entries, keys)
-- type(ctx, text): text into the focused pane, as if typed
local function type_in(ctx, text) rex.block.call("com.superlogical.terminal", "write", { block_id = ctx.block_id, data = text }) end
action{ name = "email_polish", title = "! Email: Polish", category = "Dotfiles",
  description = "Polish the active Neovim markdown buffer in place via the email agent (<leader>mdr).",
  run = function(ctx) type_in(ctx, "\27:EmailPolish\r") end }
action{ name = "email_draft", title = "! Email: Copy to Clipboard", category = "Dotfiles",
  description = "Build email HTML/.eml and copy to clipboard from the active Neovim buffer (<leader>mde).",
  run = function(ctx) type_in(ctx, "\27:EmailDraft\r") end }
action{ name = "close_spaces", title = "! Close Spaces", category = "Dotfiles",
  description = "Close the Rex sessions listed in CLOSE_SPACES.", run = function(ctx) type_in(ctx, "close_spaces\n") end }
action{ name = "refresh_aerospace", title = "! Refresh AeroSpace", category = "Dotfiles",
  description = "Kill and reopen AeroSpace so all windows fall back into place.", run = function(ctx) type_in(ctx, "refresh_aerospace\n") end }
-- cmd+shift+j: scrollback to a file, its path typed into the pane; cmd+shift+o: screen to a file, opened
action{ name = "scrollback_file_paste", title = "Scrollback to File (paste path)",
  run = function(ctx)
    local f = os.tmpname() .. ".txt"
    rex.exec({ "/bin/sh", "-c", 'rex capture -s "$1" -b "$2" --unwrap --trim > "$3"', "sh", ctx.session_id, ctx.block_id, f },
      { env = { PATH = ENV.env.PATH .. ":" .. HOME .. "/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS" } })
    type_in(ctx, f)
  end }
action{ name = "screen_file_open", title = "Screen to File (open)",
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
action{ name = "ssh_host", title = "SSH Host…",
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
action{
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
--   tabs.lua: tab numbers + folder labels; popups.lua: prefix+w/a/n close when they lose focus;
--   sweep.lua: runs for half a minute, closes hidden panes a Rex restart left as empty shells
for _, name in ipairs({ "tabs", "popups", "sweep" }) do
  rex.exec.start({ "/bin/sh", "-c", 'p="$HOME/Library/Caches/dotfiles/rex-$1.pid"; mkdir -p "${p%/*}"; '
    .. '[ -s "$p" ] && kill "$(cat "$p")" 2>/dev/null; echo $$ > "$p"; exec rex do --all "$2"', "sh", name, DOT .. "/rex/" .. name .. ".lua" },
    { detach = true, env = { PATH = ENV.env.PATH .. ":" .. HOME .. "/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS" } })
end

-- ============================================================ resume after a restart
-- Claude Code, Codex, OpenCode… come back on their own (built-in rules; `rex config check` lists them, but it also stops tabs.lua + popups.lua: reload after it).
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
