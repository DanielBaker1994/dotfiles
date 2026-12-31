-- agents.lua: prefix+a rows, every session in one call, newest update first (init.lua pick_agent). Usage: rex do ~/.dotfiles/rex/agents.lua --json
-- rows end in \30; each is agent<TAB>session<TAB>block<TAB>window<TAB>two lines, always:
--   ● the agent's own one-line summary (its terminal title); mark (● ◐ ▲ ✓ ○) and colour = state
--     session  state  tab N  tokens  model effort  what runs in the background   (columns, lined up over all agents)
local out, wide = {}, {}
local GREY = "\27[38;2;169;177;214m"
local function len(t) return #(t:gsub("[\128-\191]", "")) end -- characters, not bytes (Rex has no utf8 library)
local COLOR = { working = "\27[1;33m", running = "\27[1;36m", done = "\27[1;32m", idle = "\27[38;2;154;165;206m" } -- yellow, cyan, green, grey; anything else (blocked…) red
local MARK = { working = "●", running = "◐", done = "✓", idle = "○" } -- anything else ▲
local RED = "\27[1;38;2;255;143;163m"
local agent_records = dofile(os.getenv("HOME") .. "/.dotfiles/rex/agent_pane.lua")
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
    local records = b.placement == "placed" and agent_records(sid, b.block_id)
    if records then
      local p, state, titles = summary(records)
      if not tabs then
        tabs = {}
        for _, w in ipairs((rex.call("session.view", { session_id = sid }) or {}).windows or {}) do
          tabs[w.window_id] = w.label
        end
      end
      local t = rex.call("block.method", { session_id = sid, block_id = b.block_id, method = "title", args = {} })
      t = ((t and t.title) or ""):gsub("%c", " "):gsub("^[^%w/\"'(]+", "") -- no spinner in front
      if t == "Claude Code" or t == s.label then t = "" end -- nothing said yet
      local label, color = tabs[b.window_id] or "", COLOR[state] or RED
      local app = p.effective_app or p.app
      local tokens, model = (label:match("%(([^()]*)%)$") or ""):match("^(%S+)%s*(.*)$") -- "1 repo (354k opus med)", rex/tabs.lua
      local more = table.concat(titles, ", ")
      if #more > 40 then more = more:sub(1, 39):gsub("[\192-\255]?[\128-\191]*$", "") .. "…" end
      local cols = { s.label or "", state, "tab " .. (label:match("^%d+") or "?"), tokens or "", model or "",
        (app ~= "claude-code" and app .. "  " or "") .. (more ~= "" and "⏳ " .. more or "") }
      for i, c in ipairs(cols) do wide[i] = math.max(wide[i] or 0, len(c)) end
      out[#out + 1] = { at = p.updated_at or "", cols = cols, color = color, head = string.format("agent\t%s\t%s\t%s\t%s%s\27[0m %s", sid, b.block_id, b.window_id,
        color, MARK[state] or "▲", t ~= "" and "\27[1;38;2;192;202;245m" .. t .. "\27[0m" or "\27[38;2;154;165;206mno summary yet\27[0m") }
    end
  end
end
table.sort(out, function(a, b) return a.at > b.at end)
for i, e in ipairs(out) do
  local line = {}
  for c, text in ipairs(e.cols) do
    local pad = (" "):rep(wide[c] - len(text))
    if c == 2 then text = e.color .. text .. "\27[0m" .. GREY end
    line[c] = c == 4 and pad .. text or text .. pad -- token counts to the right
  end
  out[i] = e.head .. "\n  " .. GREY .. table.concat(line, "  "):gsub("%s+$", "") .. "\27[0m"
end
return table.concat(out, "\30")
