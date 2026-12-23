-- agents.lua: prefix+a rows, every session in one call, newest update first. Usage: rex do ~/.dotfiles/rex/agents.lua --json
-- row: agent<TAB>session<TAB>block<TAB>window<TAB>shown (session, state, app, tab, what runs in the background)
local out, width = {}, 0
local COLOR = { working = "\27[1;33m", running = "\27[1;36m", done = "\27[1;32m", idle = "\27[90m" } -- yellow, cyan, green, grey; anything else (blocked…) red
local function len(t) return #(t:gsub("[\128-\191]", "")) end -- characters, not bytes (Rex has no utf8 library)
local SHELL = { zsh = true, bash = true, fish = true, sh = true, ["-zsh"] = true, ["-bash"] = true }
-- not an agent: the shell's own slow-command status (zsh/.zshrc, app=zsh), or an agent that quit (the pane is back at its shell)
local function is_agent(p, sid, block)
  if SHELL[p.effective_app or p.app or "zsh"] then return false end
  local r = rex.call("block.method", { session_id = sid, block_id = block, method = "process", args = {} })
  return not (r and r.foreground and SHELL[r.foreground.name])
end
-- A pane has one record for the agent itself (no id) and one per subagent / background task (id + title).
-- Its own turn over but one of those still going = "running", not "done"; one waiting for you = "blocked".
-- usage: main, state, titles = summary(records)
local function summary(records)
  local main, titles, blocked = nil, {}, false
  for _, r in ipairs(records) do
    if not r.id or r.id == "" then main = main or r
    elseif r.state == "working" or r.state == "blocked" then
      titles[#titles + 1] = ((r.title or r.msg or r.id):gsub("%c", " "))
      blocked = blocked or r.state == "blocked"
    end
  end
  main = main or records[1]
  local state = main.state
  if blocked then state = "blocked"
  elseif #titles > 0 and state ~= "working" and state ~= "blocked" then state = "running" end
  return main, state, titles
end
for _, s in ipairs((rex.call("session.list") or {}).sessions or {}) do
  local sid, tabs = s.session_id, nil
  rex.call("session.attach", { session_id = sid }) -- a script can only read sessions it is attached to
  for _, b in ipairs((rex.call("session.list_blocks", { session_id = sid }) or {}).blocks or {}) do
    local r = b.placement == "placed"
      and rex.call("block.method", { session_id = sid, block_id = b.block_id, method = "program_status", args = {} })
    local p, state, titles
    if r and r.records and r.records[1] then p, state, titles = summary(r.records) end
    if p and is_agent(p, sid, b.block_id) then
      if not tabs then
        tabs = {}
        for _, w in ipairs((rex.call("session.view", { session_id = sid }) or {}).windows or {}) do
          tabs[w.window_id] = w.label
        end
      end
      width = math.max(width, len(s.label or ""))
      out[#out + 1] = { at = p.updated_at or "", ids = string.format("agent\t%s\t%s\t%s", sid, b.block_id, b.window_id),
        session = s.label or "", rest = string.format("%s● %-8s\27[0m %-12s \27[2m%s\27[0m", COLOR[state] or "\27[1;31m", state, p.effective_app or p.app, (tabs[b.window_id] or "") .. (#titles > 0 and "  ⏳ " .. table.concat(titles, ", ") or "")) }
    end
  end
end
table.sort(out, function(a, b) return a.at > b.at end)
for i, e in ipairs(out) do
  out[i] = e.ids .. "\t  \27[1m" .. e.session .. "\27[0m" .. string.rep(" ", width - len(e.session) + 2) .. e.rest
end
return table.concat(out, "\n")
