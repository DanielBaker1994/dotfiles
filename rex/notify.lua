-- notify.lua: macOS notification when a pane you aren't looking at finishes, fails, needs you, rings or dies.
--   rex do --all ~/.dotfiles/rex/notify.lua     (init.lua starts it once per config load)
-- Statuses (OSC 7501) come from Claude Code itself and from zsh (.zshrc: any command that ran >= REX_STATUS_MIN s).
-- "Looking at it" = Rex is the frontmost app and the pane is the focused one in its session's active tab.
-- A pane still blocked after 5 min gets one reminder (rex.after); any newer status cancels it.

local REMIND_AFTER = 300
local reminders = {}   -- block_id -> timer

local function rex_is_front()
  local r = rex.exec{ "/bin/sh", "-c", 'lsappinfo info -only name "$(lsappinfo front)"' }
  return r and r.stdout and r.stdout:find('"Rex"', 1, true) ~= nil
end

-- tab label of the block, and whether it is the focused pane of the active tab
local function where(ctx)
  local v = rex.session.view{ session_id = ctx.session_id }
  if not v then return "?", "?", false end
  local tab, focused = "?", false
  for _, w in ipairs(v.windows or {}) do
    if w.focused_block_id == ctx.block_id then
      tab = w.label or tab
      focused = (w.window_id == v.active_window_id)
    end
  end
  return v.label or "?", tab, focused
end

local function notify(ctx, what, body, sound)
  local session, tab, focused = where(ctx)
  if focused and rex_is_front() then return end
  local script = string.format("display notification %q with title %q subtitle %q",
    body ~= "" and body or what, "Rex · " .. session, what .. " · " .. tab)
  if sound then script = script .. string.format(" sound name %q", sound) end
  rex.exec{ "/usr/bin/osascript", "-e", script }
end

local function cancel(block)
  if reminders[block] then reminders[block]:cancel(); reminders[block] = nil end
end

local LABEL = { done = "Done", error = "Failed", blocked = "Needs you" }
local SOUND = { done = "Glass", error = "Basso", blocked = "Ping" }

rex.on("terminal.program_status_changed", function(ctx, ev)
  local rec = ev.record or {}
  cancel(ctx.block_id)
  local what = LABEL[rec.state]
  if not what then return end
  local app = rec.app or rec.effective_app
  if app and app ~= "zsh" then what = what .. " (" .. app .. ")" end
  local body = rec.msg or ""   -- Rex hands it over decoded
  notify(ctx, what, body, SOUND[rec.state])
  if rec.state == "blocked" then
    local c = { session_id = ctx.session_id, block_id = ctx.block_id }
    reminders[ctx.block_id] = rex.after(REMIND_AFTER, function()
      reminders[c.block_id] = nil
      notify(c, "Still waiting", body, "Ping")
    end)
  end
end)

rex.on("terminal.program_status_removed", function(ctx) cancel(ctx.block_id) end)
rex.on("block_closed", function(_, ev) cancel(ev.block_id) end)

rex.on("terminal.bell", function(ctx) notify(ctx, "Bell", "") end)

-- the pane's own program (not a command inside a shell) exited with an error, e.g. `rex run -- make`
rex.on("terminal.child_exited", function(ctx, ev)
  if (ev.exit_code or 0) ~= 0 then notify(ctx, "Exited " .. ev.exit_code, ev.error or "", "Basso") end
end)
