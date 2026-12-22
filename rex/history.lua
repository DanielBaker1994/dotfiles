-- history.lua: visit order behind prefix+l / prefix+L (newest first). Usage: local H = dofile(DOT .. "/rex/history.lua"); test: rex/test_history.lua
local H = {}

-- note(list, id): id is where the user is now; true if the list changed
function H.note(list, id)
  if not id or list[1] == id then return false end
  for i = #list, 1, -1 do if list[i] == id then table.remove(list, i) end end
  table.insert(list, 1, id)
  while #list > 50 do table.remove(list) end
  return true
end

-- last(list, here, alive): the most recent other place that still exists (alive = set of ids)
function H.last(list, here, alive)
  for _, id in ipairs(list) do if id ~= here and alive[id] then return id end end
end

return H
