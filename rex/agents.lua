-- agents.lua: prefix+a rows, every session in one call, newest update first. Usage: rex do ~/.dotfiles/rex/agents.lua --json
-- row: agent<TAB>session<TAB>block<TAB>window<TAB>shown (state, app, session · tab)
local out = {}
for _, s in ipairs((rex.call("session.list") or {}).sessions or {}) do
  local sid, tabs = s.session_id, nil
  rex.call("session.attach", { session_id = sid }) -- a script can only read sessions it is attached to
  for _, b in ipairs((rex.call("session.list_blocks", { session_id = sid }) or {}).blocks or {}) do
    local r = b.placement == "placed"
      and rex.call("block.method", { session_id = sid, block_id = b.block_id, method = "program_status", args = {} })
    local p = r and r.records and r.records[1]
    if p then
      if not tabs then
        tabs = {}
        for _, w in ipairs((rex.call("session.view", { session_id = sid }) or {}).windows or {}) do
          tabs[w.window_id] = w.label
        end
      end
      out[#out + 1] = { at = p.updated_at or "", row = string.format("agent\t%s\t%s\t%s\t  %-8s %s  \27[2m%s · %s\27[0m", sid, b.block_id, b.window_id,
        p.state, p.effective_app or p.app, s.label, tabs[b.window_id] or "") }
    end
  end
end
table.sort(out, function(a, b) return a.at > b.at end)
for i, e in ipairs(out) do out[i] = e.row end
return table.concat(out, "\n")
