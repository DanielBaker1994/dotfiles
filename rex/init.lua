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

rex.action{
  name  = "last_tab",
  title = "Last Tab / Window",
  run   = function(ctx)
    rex.call("focus_history.reverse", {
      session_id    = ctx.session_id,        -- stay in this workspace
      not_window_id = current_window_id(ctx), -- …but a different window than the current one
    })
  end,
}

rex.action{
  name  = "last_workspace",
  title = "Last Workspace / Session",
  run   = function(ctx)
    rex.call("focus_history.reverse", {
      not_session_id = ctx.session_id,       -- land in a different session
    })
  end,
}

rex.bind("ctrl+b>l", "last_tab")              -- herdr: last tab (tmux last window)
rex.bind("ctrl+b>shift+l", "last_workspace")  -- herdr: last workspace

-- ============================================================ panes
rex.bind("ctrl+b>z", "pane.zoom")
rex.bind("ctrl+b>shift+1", "pane.move_to_new_tab") -- ! break pane
rex.bind("ctrl+b>x", "pane.close")

-- ============================================================ sessions: picker, new, rename
local HOME = os.getenv("HOME")
local DOT = HOME .. "/.dotfiles"
local TERM_SHELL = "com.superlogical.terminal.shell"
local ENV = { env = { PATH = HOME .. "/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin" } }

local function sh(argv) local r = rex.exec(argv, ENV); return r and r.ok, r and (r.stdout or ""):gsub("%s+$", "") or "" end
local function sleep(s) rex.exec({ "/bin/sleep", tostring(s) }) end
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

-- show session NAME (switch to a live one with that label, else create it in PATH running CMD)
local function open_session(name, path, cmd)
  for _, s in ipairs((rex.call("session.list", {}) or {}).sessions or {}) do
    if s.label == name then return rex.client.queue("session.select", { session_id = s.session_id }) end
  end
  local opts = { cwd = expand(path or HOME) }
  if cmd and cmd ~= "" then opts.command = { "/bin/bash", "-c", cmd .. '; exec "${SHELL:-/bin/bash}" -l' } end
  local made = assert(rex.call("session.create", {
    label = name,
    initial_windows = { { window_label = name, layout = rex.layout.block{ flavor = TERM_SHELL, options = opts } } },
  }))
  rex.client.queue("session.select", { session_id = made.session_id })
end

-- prefix+w: rex/pick.sh in a floating pane; when it closes, open what it wrote
rex.action{
  name = "pick_session",
  title = "Pick Session (sesh + live)",
  run = function(ctx)
    local out = os.tmpname(); os.remove(out)
    local w = window_of(ctx)
    local layer = assert(rex.session.new_layer{
      session_id = ctx.session_id, window_id = w.window_id, bounds = { 0.06, 0.06, 0.88, 0.88 }, focus = true,
      layout = rex.layout.block{ flavor = TERM_SHELL, label = "sessions",
        options = { command = { DOT .. "/rex/pick.sh", out }, exit = { on_completion = true } } },
    })
    local popup = layer.block_ids[1]
    for _ = 1, 6000 do   -- 10 min
      if not rex.session.describe_block{ block_id = popup } then break end
      sleep(0.1)
    end
    local f = io.open(out); if not f then return end
    local line = f:read("*l") or ""; f:close(); os.remove(out)
    local kind, a, b, c = line:match("^(%w+)\t([^\t]*)\t?([^\t]*)\t?(.*)$")
    if kind == "live" then rex.client.queue("session.select", { session_id = a })
    elseif kind == "open" then open_session(a, b, c) end
  end,
}

-- worktree_on_create as bash/worktree.sh sees it: "on …" | "off …" | "ask"
local function wt_state() local _, s = sh({ DOT .. "/bash/worktree.sh", "--state" }); return s end

-- prefix+n: name (or folder) -> Twigly worktrees in ~/jira/NAME when on, else ~/jira/NAME; saved for prefix+w
rex.action{
  name = "new_session",
  title = "New Named Session",
  run = function(ctx)
    local state = wt_state()
    local input = rex.ui.input{ title = "New session (worktrees: " .. state:match("^%S+") .. ")",
      placeholder = "ticket/name, or a folder path", confirm = "Create" }
    if not input or input:match("^%s*$") then return end
    input = input:gsub("^%s+", ""):gsub("%s+$", ""):gsub("/$", "")
    local path = expand(input)
    local name = path:match("([^/]+)$")
    if not is_dir(path) then
      if state == "ask" then
        local yes = rex.ui.pick{ title = "Make Twigly worktrees for new sessions? (saved; flip: New Session Worktrees On/Off)",
          items = { { id = "true", title = "Yes, worktrees" }, { id = "false", title = "No, plain folder" } } }
        if not yes then return end
        sh({ DOT .. "/bash/worktree.sh", "--set", yes }); state = yes == "true" and "on" or "off"
      end
      local _, settings = sh({ DOT .. "/bash/worktree.sh", "--settings" })
      local base = expand(select(2, settings:match("^([^\n]*)\n([^\n]*)")) or "~/jira")
      path = base .. "/" .. name
      if state:match("^on") then
        local items = {}
        for line in io.lines(HOME .. "/external/twigly.toml") do
          local repo = line:match('^path = "(.*)"$')
          if repo then items[#items + 1] = { id = repo, title = repo, selected = true } end
        end
        local repos = #items > 0 and rex.ui.pick{ title = "Repos for " .. name, items = items, multiple = true } or nil
        if repos and #repos > 0 then
          local argv = { DOT .. "/bash/worktree.sh", name }
          for _, r in ipairs(repos) do argv[#argv + 1] = r end
          local ok, dir = sh(argv)
          dir = dir:match("([^\n]*)$")
          if ok and is_dir(dir) then path = dir end
        end
      end
      rex.exec({ "/bin/mkdir", "-p", path })
    end
    sh({ "zoxide", "add", path })
    -- remember it in ~/external/sesh-created.toml (prefix+w lists it) unless sesh already knows the name
    local _, known = sh({ "sesh", "list", "-c" })
    if not ("\n" .. known .. "\n"):find("\n" .. name .. "\n", 1, true) then
      local f = io.open(HOME .. "/external/sesh-created.toml", "a")
      if f then f:write(string.format('\n[[session]]\nname = "%s"\npath = "%s"\n', name, (path:gsub("^" .. HOME, "~")))); f:close() end
    end
    open_session(name, path)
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
rex.bind("ctrl+b>a", "pane.go_to")                   -- Go to Anything
-- title bar like Ghostty's hidden titlebar: cycles always / on hover / hidden (setup.sh sets hidden)
rex.bind("ctrl+b>shift+t", "client.setting.interface.toolbar.auto_hide_toolbar")

-- ============================================================ copy mode / paste / help
rex.bind("ctrl+b>[", "pane.copy_mode.enter")
rex.bind("ctrl+b>shift+/", "pane.copy_mode.enter") -- ? (herdr copy_mode)
rex.bind("ctrl+b>/", "client.palette.toggle")      -- / (herdr help -> command palette)
rex.bind("ctrl+b>]", "pane.paste")

rex.bind("ctrl+b>f", "pane.copy_mode.enter")
rex.bind("ctrl+b>y", "pane.copy_mode.enter")

-- ============================================================ layout cycle -> rebalance
-- tmux next-layout / herdr cycle-layout have no Rex equivalent.
rex.bind("ctrl+b>space", "pane.balance")
rex.bind("ctrl+b>backspace", "pane.balance")

-- herdr prefix+e (edit scrollback) -> copy mode (read scrollback)
rex.bind("ctrl+b>e", "pane.copy_mode.enter")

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
