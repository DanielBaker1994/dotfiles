-- agent_pane.lua: is an agent (Claude…) running in this pane? Usage: local records = dofile(DOT .. "/rex/agent_pane.lua")(session_id, block_id)
-- its program status records, or nil: no agent, the shell's own slow-command status (zsh/.zshrc, app=zsh), or an agent that quit (back at its shell)
local SHELL = { zsh = true, bash = true, fish = true, sh = true, ["-zsh"] = true, ["-bash"] = true }
return function(sid, block)
  local function ask(method) return rex.call("block.method", { session_id = sid, block_id = block, method = method, args = {} }) end
  local r = ask("program_status")
  local p = r and r.records and r.records[1]
  if not p then -- Rex drops "done" once you have seen it: Claude in front without a status is idle
    local proc = ask("process")
    return proc and proc.foreground and proc.foreground.name == "claude" and { { app = "claude-code", state = "idle" } } or nil
  end
  if SHELL[p.effective_app or p.app or "zsh"] then return nil end
  local proc = ask("process")
  if proc and proc.foreground and SHELL[proc.foreground.name] then return nil end
  return r.records
end
