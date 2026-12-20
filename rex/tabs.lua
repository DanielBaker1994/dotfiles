-- tabs.lua: number every tab by its position ("1 dotfiles", "2 api"), so prefix+1..9 match what you see.
--   rex do --all ~/.dotfiles/rex/tabs.lua     (init.lua starts it once; renaming a tab keeps the number)
-- Unnamed tabs get their focused pane's folder; a name you give (prefix+,) is kept after the number.
-- A pane running Claude adds " (82k opus med)": tokens in its context, model family, effort level (written by rex/claude-status.sh).

-- the name part of a label: "" for Rex's default "Window 1a2b3c4d" or a bare number
local function base(label, pwd_name)
  local b = (label or ""):gsub(" ◆ .*$", "")   -- ◆: older format
  repeat local n; b, n = b:gsub(" %(%d+k?[ %a]*%)$", "") until n == 0   -- every token suffix
  b = b:gsub("^%d+ ", "")
  if b:match("^Window %x+$") or b:match("^%d+$") then return "" end
  if pwd_name and b == pwd_name then return "" end   -- our own folder label: recompute it
  return b
end

local auto = {}   -- window_id -> folder name we put there (so a folder change updates it)

local function folder(sid, w)
  local b = w.focused_block_id
  if not b then return nil end
  local r = rex.call("block.method", { session_id = sid, block_id = b, method = "process", args = {} })
  r = r and (r.result or r)
  local pwd = r and ((r.foreground and r.foreground.cwd) or (r.child and r.child.cwd))
  if type(pwd) ~= "string" or pwd == "" then return nil end
  pwd = pwd:gsub("/$", "")
  if pwd == os.getenv("HOME") then return "~" end
  return pwd:match("([^/]+)$")
end

local TOKENS = os.getenv("HOME") .. "/Library/Caches/dotfiles/claude-tokens/"

-- " (82k med)" for the first pane in window w that still runs claude and has a statusLine file
local function tokens(sid, w)
  for _, layer in ipairs(w.layers or {}) do
    for _, b in ipairs(layer.blocks or {}) do
      local f = io.open(TOKENS .. b.block_id)
      if f then
        local t = f:read("*l"); f:close()
        local r = rex.call("block.method", { session_id = sid, block_id = b.block_id, method = "process", args = {} })
        local fg = r and (r.result or r).foreground
        if t and fg and (fg.argv0 or ""):match("claude") then return " (" .. t .. ")" end
        if fg and not (fg.argv0 or ""):match("claude") then os.remove(TOKENS .. b.block_id) end   -- claude exited
      end
    end
  end
  return ""
end

local function renumber(sid)
  if not sid then return end
  rex.call("session.attach", { session_id = sid })   -- a script can only read sessions it is attached to
  local view = rex.session.view{ session_id = sid }
  if not view then return end
  for i, w in ipairs(view.windows or {}) do
    local name = base(w.label, auto[w.window_id])
    local want
    if name == "" then
      local f = folder(sid, w)
      auto[w.window_id] = f
      want = f and (i .. " " .. f) or tostring(i)
    else
      auto[w.window_id] = nil
      want = i .. " " .. name
    end
    want = want .. tokens(sid, w)
    if w.label ~= want then
      rex.session.set_window_label{ session_id = sid, window_id = w.window_id, label = want }
    end
  end
end

for _, ev in ipairs({ "window_created", "window_closed", "window_label_changed", "session_view_changed", "terminal.pwd_changed" }) do
  rex.on(ev, function(ctx) renumber(ctx.session_id) end)
end
rex.on("session_created", function(_, ev) renumber(ev.session and ev.session.session_id) end)
for _, s in ipairs((rex.call("session.list", {}) or {}).sessions or {}) do renumber(s.session_id) end
