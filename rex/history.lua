-- history.lua: visit order behind prefix+l / prefix+L (newest first) and the "used today" group on top of prefix+w. Usage: local H = dofile(DOT .. "/rex/history.lua"); test: rex/test_history.lua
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

-- today(t): the day a visit counts for; it starts at 4am, so working past midnight doesn't reshuffle the list
function H.today(t) return os.date("%Y-%m-%d", (t or os.time()) - 4 * 3600) end

-- today_first(rows, is_today): rows used today, then the rest; both keep their given order, so a row moves once a day at most
function H.today_first(rows, is_today)
  local out = {}
  for _, r in ipairs(rows) do if is_today(r) then out[#out + 1] = r end end
  for _, r in ipairs(rows) do if not is_today(r) then out[#out + 1] = r end end
  return out
end

return H
