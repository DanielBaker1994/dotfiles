-- ~/.config/rex/init.lua  (tracked at ~/.dotfiles/rex/init.lua; ./setup.sh links it)
-- Leader is ctrl+b (the old herdr/tmux keys). prefix+w = session picker (rex/pick.sh, fzf in a float),
-- prefix+n = new named session (+ Twigly worktrees), prefix+, / . / $ = rename tab / pane / session.

-- ============================================================ basics
-- Cmd+K clears the focused terminal (Rex's canonical clear).
rex.bind("cmd+k", "pane.send_key", { key = "ctrl+l" })
-- Cmd+Shift+K = Rex's built-in session switcher.
rex.bind("shift+cmd+k", "session.switch")

-- ctrl+b twice sends a literal ctrl+b to the focused program (prefix-prefix).
rex.bind("ctrl+b>ctrl+b", "pane.send_key", { key = "ctrl+b" })

-- ============================================================ vim-aware HJKL (tmux is_vim / herdr vim-nav)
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
  if name == "vi" or name == "view" then return true end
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

-- ============================================================ pane focus (prefix+hjkl)
rex.bind("ctrl+b>h", "pane.focus", { direction = "left",  wrap = false })
rex.bind("ctrl+b>j", "pane.focus", { direction = "down",  wrap = false })
rex.bind("ctrl+b>k", "pane.focus", { direction = "up",    wrap = false })
-- prefix+l is "last tab" below (herdr focus_pane_right is empty; ctrl+l navigates)
rex.bind("ctrl+b>o", "pane.focus_next")

-- ============================================================ splits
-- herdr: prefix+- horizontal (stacked), prefix+| vertical (side by side);
-- tmux legacy % and ".
rex.bind("ctrl+b>-", "pane.split", { direction = "down" })
rex.bind("ctrl+b>shift+\\", "pane.split", { direction = "right" }) -- |
rex.bind("ctrl+b>shift+5", "pane.split", { direction = "right" })  -- %
rex.bind("ctrl+b>shift+'", "pane.split", { direction = "down" })   -- "

-- ============================================================ tabs / windows
rex.bind("ctrl+b>c", "client.tab.new")                 -- tmux new window
rex.bind("ctrl+b>t", "client.tab.new")                 -- herdr new tab
rex.bind("ctrl+b>p", "client.tab.previous")            -- tmux previous window
rex.bind("ctrl+b>,", "client.tab.rename")              -- ,
rex.bind("ctrl+b>shift+7", "client.tab.close")         -- & (kill window)
rex.bind("ctrl+b>shift+.", "client.tab.move.forward")  -- > (swap/move right)
rex.bind("ctrl+b>shift+,", "client.tab.move.backward") -- < (swap/move left)
rex.bind("ctrl+b>1", "client.tab.goto", { index = 1 })
rex.bind("ctrl+b>2", "client.tab.goto", { index = 2 })
rex.bind("ctrl+b>3", "client.tab.goto", { index = 3 })
rex.bind("ctrl+b>4", "client.tab.goto", { index = 4 })
rex.bind("ctrl+b>5", "client.tab.goto", { index = 5 })
rex.bind("ctrl+b>6", "client.tab.goto", { index = 6 })
rex.bind("ctrl+b>7", "client.tab.goto", { index = 7 })
rex.bind("ctrl+b>8", "client.tab.goto", { index = 8 })
rex.bind("ctrl+b>9", "client.tab.goto", { index = 9 })

-- ============================================================ last tab / last workspace
-- herdr: prefix+l = last tab (previous window in THIS workspace/session);
--        prefix+shift+l = last workspace (previous session).
-- Rex's focus history walks every focus change including pane focus, so a bare
-- navigate.back lands on the last PANE. Skip same-window / same-session hops
-- with focus_history.reverse's filters instead.

local function current_window_id(ctx)
  local d = rex.session.describe_block{ block_id = ctx.block_id }
  if d == nil or d.block == nil then return nil end
  return d.block.window_id
end

-- prefix+l / prefix+L flip between the last two tabs / sessions (tmux last-window). The first press uses the
-- app's back history (client.navigate.back); after that the pair is remembered here and flipped.
local flip_tabs, flip_sessions = {}, {}   -- flip_tabs per session

local function flip_to(m, here, show)
  local there = (m.to == nil or m.to == here) and m.from or nil
  if there and there ~= here then
    m.from, m.to = here, there
    return show(there)
  end
  m.from, m.to = here, nil
  rex.client.queue("client.navigate.back")
end

rex.action{
  name  = "last_tab",
  title = "Last Tab / Window",
  run   = function(ctx)
    flip_tabs[ctx.session_id] = flip_tabs[ctx.session_id] or {}
    flip_to(flip_tabs[ctx.session_id], current_window_id(ctx), function(id) rex.client.queue("session.select", { session_id = ctx.session_id, window_id = id }) end)
  end,
}

rex.action{
  name  = "last_workspace",
  title = "Last Workspace / Session",
  run   = function(ctx)
    flip_to(flip_sessions, ctx.session_id, function(id) rex.client.queue("session.select", { session_id = id }) end)
  end,
}

rex.bind("ctrl+b>l", "last_tab")              -- herdr: last tab (tmux last window)
rex.bind("ctrl+b>shift+l", "last_workspace")  -- herdr: last workspace

-- ============================================================ panes
rex.bind("ctrl+b>z", "pane.zoom")
rex.bind("ctrl+b>shift+1", "pane.move_to_new_tab") -- ! break pane
rex.bind("ctrl+b>x", "pane.close")

-- ============================================================ sessions: picker, new, rename
-- Actions only open the popup / ask the questions and return at once (Rex stops an action after 30 s);
-- rex/pick.sh does the rest and shows the session with `rex -C CLIENT do session.select` (needs Remote Control on).
local HOME = os.getenv("HOME")
local DOT = HOME .. "/.dotfiles"
local PICK = DOT .. "/rex/pick.sh"
local TERM_SHELL = "com.superlogical.terminal.shell"
local ENV = { env = { PATH = HOME .. "/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin" } }

local function sh(argv) local r = rex.exec(argv, ENV); return r and r.ok, r and (r.stdout or ""):gsub("%s+$", "") or "" end
local function expand(p) return (p:gsub("^~", HOME)) end
local function is_dir(p) return rex.exec({ "/bin/test", "-d", p }).ok end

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

-- prefix+w: rex/pick.sh (fzf) in a floating pane; it switches/creates the session itself
rex.action{
  name = "pick_session",
  title = "Pick Session (sesh + live)",
  run = function(ctx)
    local w = window_of(ctx)
    if not w then return rex.client.queue("session.switch") end   -- session without a tab: Rex's own switcher
    assert(rex.session.new_layer{
      session_id = ctx.session_id, window_id = w.window_id, bounds = { 0.06, 0.06, 0.88, 0.88 }, focus = true,
      layout = rex.layout.block{ flavor = TERM_SHELL, label = "sessions",
        options = { command = { PICK, ctx.client_id or "" }, exit = { on_completion = true } } },
    })
  end,
}

-- worktree_on_create as bash/worktree.sh sees it: "on …" | "off …" | "ask"
local function wt_state() local _, s = sh({ DOT .. "/bash/worktree.sh", "--state" }); return s end

-- prefix+n: asks name (+ worktrees y/n once, + repos), then pick.sh --new makes ~/jira/NAME and opens it
rex.action{
  name = "new_session",
  title = "New Named Session",
  run = function(ctx)
    local state = wt_state()
    local input = rex.ui.input{ title = "New session", placeholder = "TICKET or ~/dir",
      confirm = "Create" .. (state:match("^on") and " + worktrees" or "") }
    if not input or input:match("^%s*$") then return end
    input = input:gsub("^%s+", ""):gsub("%s+$", ""):gsub("/$", "")
    local argv = { PICK, "--new", ctx.client_id or "", input }
    if not is_dir(expand(input)) then
      if state == "ask" then
        local yes = rex.ui.pick{ title = "Make Twigly worktrees for new sessions? (saved; flip: New Session Worktrees On/Off)",
          items = { { id = "true", title = "Yes, worktrees" }, { id = "false", title = "No, plain folder" } } }
        if not yes then return end
        sh({ DOT .. "/bash/worktree.sh", "--set", yes }); state = yes == "true" and "on" or "off"
      end
      if state:match("^on") then
        local items = {}
        for line in io.lines(HOME .. "/external/twigly.toml") do
          local repo = line:match('^path = "(.*)"$')
          if repo then items[#items + 1] = { id = repo, title = repo, selected = true } end
        end
        local repos = #items > 0 and rex.ui.pick{ title = "Repos for " .. input:match("([^/]+)$"), items = items, multiple = true } or nil
        if repos == nil and #items > 0 then return end   -- esc
        for _, r in ipairs(repos or {}) do argv[#argv + 1] = r end
      end
    end
    assert(rex.exec.start(argv, { env = ENV.env, detach = true }))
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
rex.bind("ctrl+b>shift+4", "session.rename")         -- $ (tmux)
rex.bind("ctrl+b>.", "pane.rename")
rex.bind("ctrl+b>g", "pane.go_to")                   -- Go to Anything
-- title row like Ghostty's hidden titlebar: cycles always / on hover / hidden (setup.sh: hidden, tabs in left sidebar)
rex.bind("ctrl+b>shift+t", "client.setting.interface.toolbar.auto_hide_toolbar")
rex.bind("ctrl+b>b", "client.sidebar.toggle")        -- show/hide the tab sidebar

-- ============================================================ copy mode / paste / help
rex.bind("ctrl+b>[", "pane.copy_mode.enter")
rex.bind("ctrl+b>shift+/", "pane.copy_mode.enter") -- ? (herdr copy_mode)
rex.bind("ctrl+b>/", "client.palette.toggle")      -- / (herdr help -> command palette)
rex.bind("ctrl+b>]", "pane.paste")


-- ============================================================ layout cycle -> rebalance
-- tmux next-layout / herdr cycle-layout have no Rex equivalent.

-- herdr prefix+e (edit scrollback) -> copy mode (read scrollback)

-- ============================================================ herdr plugins, ported
-- popup(ctx, label, argv[, bounds]): a float over the current tab running argv; it closes when argv exits
local function popup(ctx, label, argv, bounds)
  local w = window_of(ctx)
  if not w then return end
  assert(rex.session.new_layer{
    session_id = ctx.session_id, window_id = w.window_id, bounds = bounds or { 0.06, 0.06, 0.88, 0.88 }, focus = true,
    layout = rex.layout.block{ flavor = TERM_SHELL, label = label, options = { command = argv, exit = { on_completion = true } } },
  })
end
local function bg(argv) assert(rex.exec.start(argv, { env = ENV.env, detach = true })) end
local COPY = DOT .. "/rex/copy-path.py"

-- prefix+f hint paths/URLs/ids on screen (letters copy, shift+letter pastes); prefix+y copy last output;
-- prefix+F fzf over scrollback (enter copy, ^o paste); prefix+e scrollback in nvim
rex.action{ name = "copy_path", title = "Copy Path (hints)", run = function(ctx) bg({ COPY, "open", ctx.session_id, ctx.block_id }) end }
rex.action{ name = "copy_output", title = "Copy Last Command Output", run = function(ctx) bg({ COPY, "copy-output", ctx.session_id, ctx.block_id }) end }
rex.action{ name = "grab_scrollback", title = "Grab from Scrollback (fzf)",
  run = function(ctx) popup(ctx, "grab", { COPY, "grab", ctx.session_id, ctx.block_id }) end }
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

-- prefix+a: agents (panes reporting a program status, e.g. Claude) across sessions, fzf; enter jumps there
rex.action{ name = "pick_agent", title = "Pick Agent Pane",
  run = function(ctx) popup(ctx, "agents", { PICK, "--agents", ctx.client_id or "" }) end }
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
rex.action{ name = "email_draft", title = "! Email: Build & Open Draft (.eml)", category = "Dotfiles",
  description = "Build .eml + clipboard and open the Outlook draft from the active Neovim buffer (<leader>mde).",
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
    local h = io.open(f, "w"); h:write(type(screen) == "table" and (screen.text or "") or tostring(screen or "")); h:close()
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

-- tab numbers: rex/tabs.lua listens to every session (restarted on each config load to pick up changes)
-- pid file, not pkill -f: a pattern would also kill any shell whose command line mentions tabs.lua
rex.exec.start({ "/bin/sh", "-c", 'p="$HOME/Library/Caches/dotfiles/rex-tabs.pid"; mkdir -p "${p%/*}"; '
  .. '[ -s "$p" ] && kill "$(cat "$p")" 2>/dev/null; echo $$ > "$p"; exec rex do --all "$1"', "sh", DOT .. "/rex/tabs.lua" },
  { detach = true, env = { PATH = ENV.env.PATH .. ":" .. HOME .. "/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS" } })

-- ============================================================ resize mode (herdr prefix+r)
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
