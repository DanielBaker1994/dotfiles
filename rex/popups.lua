-- popups.lua: prefix+w / prefix+a / prefix+n close when they lose focus (click another pane, change tab). Usage: started by init.lua; by hand: rex do --all ~/.dotfiles/rex/popups.lua
local POPUP = { ["Open Session"] = true, ["Open Agent"] = true, ["New Session"] = true } -- block labels, set in init.lua
local seen = {} -- popups that had focus: one still being opened must not be closed

rex.on("session_view_changed", function(ctx)
  local sid = ctx.session_id
  if not sid then return end
  rex.call("session.attach", { session_id = sid }) -- a script can only read sessions it is attached to
  local view = rex.call("session.view", { session_id = sid })
  for _, w in ipairs(view and view.windows or {}) do
    for _, layer in ipairs(w.layers or {}) do
      for _, b in ipairs(layer.kind == "floating" and layer.blocks or {}) do
        if POPUP[b.label or ""] then
          if w.focused_block_id == b.block_id and w.window_id == view.active_window_id then seen[b.block_id] = true
          elseif seen[b.block_id] then
            seen[b.block_id] = nil
            rex.call("block.close", { session_id = sid, block_id = b.block_id })
          end
        end
      end
    end
  end
end)
