-- test_history.lua: prefix+l / prefix+L visit order. Usage: nvim -l rex/test_history.lua
local H = dofile((arg[0]:match("^(.*)/") or ".") .. "/history.lua")
local list, alive, here = {}, { A = true, B = true, C = true }, nil
local function go(id) H.note(list, here); here = id end      -- any switch: the key notes where it was pressed
local function L() H.note(list, here); here = H.last(list, here, alive) or here; H.note(list, here); return here end
local function eq(what, got, want) assert(got == want, what .. ": got " .. tostring(got) .. " wanted " .. want); print("ok   " .. what) end
here = "A"; eq("nothing visited yet: stay", L(), "A")
go("B"); eq("L goes back", L(), "A"); eq("L again flips", L(), "B")
go("C"); go("B"); eq("after A L B, w C, w B: L is C, not A", L(), "C")
alive.B = nil; eq("closed session is skipped", L(), "A")
here = "B"; alive.B = true; eq("a switch made by mouse is noticed on L", L(), "A")
