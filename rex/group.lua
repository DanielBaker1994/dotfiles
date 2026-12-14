-- group.lua: watchdog. A session named UAT* / PRD* / PROD* / DEV*, however it was made, becomes a tab of session REMOTE,
-- tabs sorted by name, REMOTE at the top.   rex do --all ~/.dotfiles/rex/group.lua     (init.lua starts it on every config load)

local GROUP = "REMOTE"
local function grouped(name) return name:match("^UAT") or name:match("^PRD") or name:match("^PROD") or name:match("^DEV") end

-- "2 UAT1R (82k med)" (rex/tabs.lua's number and token suffix) -> "UAT1R"
local function tab_name(label)
  local b = (label or ""):gsub("^%d+ ", "")
  repeat local n; b, n = b:gsub(" %(%d+k?[ %a]*%)$", "") until n == 0
  return b
end

-- natural order: DEV2 before DEV10
local function key(w) return (tab_name(w.label):lower():gsub("%d+", function(d) return string.format("%09d", tonumber(d)) end)) end

local function windows(sid)
  rex.call("session.attach", { session_id = sid })   -- a script can only read sessions it is attached to
  local view = rex.session.view{ session_id = sid }
  return view and view.windows or {}
end

local function sessions() return (rex.call("session.list", {}) or {}).sessions or {} end

-- window_id -> name we just gave it: rex/tabs.lua can overwrite a brand new tab with its folder name, so put it back once
local pending = {}

local function sort_tabs(sid)
  for _, w in ipairs(windows(sid)) do
    local name = pending[w.window_id]
    if name and not grouped(tab_name(w.label)) then
      pending[w.window_id] = nil
      rex.call("session.set_window_label", { session_id = sid, window_id = w.window_id, label = name })
    end
  end
  local have, want = windows(sid), windows(sid)
  table.sort(want, function(a, b) return key(a) < key(b) end)
  for i, w in ipairs(want) do
    if have[i].window_id ~= w.window_id then
      for _, x in ipairs(want) do rex.call("session.move_window", { session_id = sid, window_id = x.window_id }) end
      return
    end
  end
end

-- the app windows attached to a session, so they can follow it into REMOTE
local function apps(sid)
  local ids = {}
  for _, c in ipairs((rex.call("session.list_clients", { session_id = sid }) or {}).clients or {}) do
    if c.info and c.info.kind == "app" then ids[#ids + 1] = c.client_id end
  end
  return ids
end

local function sweep()
  local target
  for _, s in ipairs(sessions()) do if s.label == GROUP then target = s.session_id end end
  for _, s in ipairs(sessions()) do
    local sid, name = s.session_id, s.label or ""
    if grouped(name) then
      local wins = windows(sid)
      for _, w in ipairs(wins) do
        pending[w.window_id] = name
        rex.call("session.set_window_label", { session_id = sid, window_id = w.window_id, label = name })
      end
      if not target then   -- the first one simply becomes REMOTE
        rex.call("session.set_label", { session_id = sid, label = GROUP })
        target = sid
      else
        local clients = apps(sid)
        for _, w in ipairs(wins) do
          rex.call("session.transfer_window", { session_id = sid, window_id = w.window_id, to_session_id = target, focus = true })
        end
        if #windows(sid) == 0 then
          for _, c in ipairs(clients) do
            pcall(rex.exec, { "rex", "-C", c, "do", "session.select", "session_id=" .. target })
          end
          rex.call("session.destroy", { session_id = sid })
        end
      end
    end
  end
  if not target then return end
  sort_tabs(target)
  local first = sessions()[1]   -- REMOTE stays at the top of the sidebar
  if first and first.session_id ~= target then
    rex.call("session.move", { session_id = target, before_session_id = first.session_id })
  end
end

for _, ev in ipairs({ "session_created", "session_label_changed", "window_created", "window_label_changed" }) do
  rex.on(ev, function() sweep() end)
end
sweep()
