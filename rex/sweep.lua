-- sweep.lua: after a Rex restart, close the popup / lazygit panes (hidden or left open) that came back as empty shells. Usage: started by init.lua; by hand: rex do ~/.dotfiles/rex/sweep.lua
local KINDS = { sessions = true, agents = true, newprompt = true, lazygit = true, claude = true } -- hidden: labels are kind@…; shell@ and scratch@ are real shells: never touched
local OPEN = { ["Open Session"] = true, ["Open Agent"] = true, ["New Session"] = true, lazygit = true, ["copy-path"] = true } -- left open: floating panes with these labels (init.lua)

local function close_if_shell(sid, id)
  local r = rex.call("block.method", { session_id = sid, block_id = id, method = "process", args = {} })
  local p = r and (r.result or r)
  local name = p and p.foreground and p.foreground.name
  if name == "zsh" or name == "bash" then rex.call("block.close", { session_id = sid, block_id = id }) end
end

local function sweep()
  for _, s in ipairs((rex.call("session.list") or {}).sessions or {}) do
    local sid = s.session_id
    rex.call("session.attach", { session_id = sid }) -- a script can only read sessions it is attached to
    for _, b in ipairs((rex.call("session.list_blocks", { session_id = sid }) or {}).blocks or {}) do
      if b.placement == "detached" and KINDS[(b.label or ""):match("^(%a+)@") or ""] then close_if_shell(sid, b.block_id) end
    end
    for _, w in ipairs((rex.call("session.view", { session_id = sid }) or {}).windows or {}) do
      for _, layer in ipairs(w.layers or {}) do
        for _, b in ipairs(layer.kind == "floating" and layer.blocks or {}) do
          if OPEN[b.label or ""] then close_if_shell(sid, b.block_id) end
        end
      end
    end
  end
end

for _, wait in ipairs({ 3, 10, 20 }) do -- restored shells take a moment to start
  rex.sleep(wait)
  sweep()
end
