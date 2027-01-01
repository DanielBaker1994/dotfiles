-- sweep.lua: after a Rex restart, close the hidden popup / lazygit panes that came back as empty shells. Usage: started by init.lua; by hand: rex do ~/.dotfiles/rex/sweep.lua
local KINDS = { sessions = true, agents = true, newprompt = true, lazygit = true } -- labels are kind@…; shell@ and scratch@ are real shells: never touched

local function sweep()
  for _, s in ipairs((rex.call("session.list") or {}).sessions or {}) do
    local sid = s.session_id
    rex.call("session.attach", { session_id = sid }) -- a script can only read sessions it is attached to
    for _, b in ipairs((rex.call("session.list_blocks", { session_id = sid }) or {}).blocks or {}) do
      if b.placement == "detached" and KINDS[(b.label or ""):match("^(%a+)@") or ""] then
        local r = rex.call("block.method", { session_id = sid, block_id = b.block_id, method = "process", args = {} })
        local p = r and (r.result or r)
        local name = p and p.foreground and p.foreground.name
        if name == "zsh" or name == "bash" then rex.call("block.close", { session_id = sid, block_id = b.block_id }) end
      end
    end
  end
end

for _, wait in ipairs({ 3, 10, 20 }) do -- restored shells take a moment to start
  rex.sleep(wait)
  sweep()
end
