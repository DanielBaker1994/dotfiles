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

-- prefix+w: used today on top, sidebar order kept inside both groups
local day = {}
local function W() return table.concat(H.today_first({ "A", "B", "C", "D" }, function(id) return day[id] == "today" end)) end
eq("nothing used today: sidebar order", W(), "ABCD")
day.C = "today"; eq("C used today goes on top", W(), "CABD")
day.B = "today"; eq("B too: sidebar order, not most recent", W(), "BCAD")
day.C = "today"; eq("using C again moves nothing", W(), "BCAD")
day.B = "yesterday"; eq("yesterday doesn't count", W(), "CABD")
local t = os.time{ year = 2026, month = 12, day = 22, hour = 23 }
eq("1am is still the same day", H.today(t + 2 * 3600), H.today(t))
eq("5am is a new day", H.today(t + 6 * 3600), "2026-12-23")

-- prefix+A: the real init.lua against a fake Rex (throwaway HOME); panes a1 a2 = agents (a2: no status left, already seen), sh1 = shell beside a1, sh2 = other session
local dot = vim.fn.fnamemodify((arg[0]:match("^(.*)/") or "."), ":p"):gsub("/rex/?$", "")
local home = vim.fn.tempname(); vim.fn.mkdir(home .. "/Library/Caches/dotfiles", "p"); vim.uv.fs_symlink(dot, home .. "/.dotfiles")
local getenv = os.getenv; os.getenv = function(k) if k == "HOME" then return home end return getenv(k) end
local place = { a1 = { "S1", "w1" }, sh1 = { "S1", "w1" }, a2 = { "S2", "w2" }, sh2 = { "S3", "w3" } }
local agent, at, acts, binds = { a1 = "done", a2 = "seen" }, "a1", {}, {}
local attached = {}   -- like Rex: a session is readable only once attached
local nothing; nothing = setmetatable({}, { __index = function() return nothing end, __call = function() return nil end })
local api = {
  ["session.list"] = function() return { sessions = { { session_id = "S1", label = "1" }, { session_id = "S2", label = "2" }, { session_id = "S3", label = "3" } } } end,
  ["session.attach"] = function(a) attached[a.session_id] = true end,
  ["session.list_blocks"] = function(a) local t = {} if not attached[a.session_id] then return nil end for id, p in pairs(place) do if p[1] == a.session_id then t[#t + 1] = { block_id = id, window_id = p[2], placement = "placed" } end end return { blocks = t } end,
  ["block.method"] = function(a) if a.method == "program_status" then return { records = agent[a.block_id] == "done" and { { state = "done", app = "claude-code" } } or {} } end return { foreground = { name = agent[a.block_id] and "claude" or "zsh" } } end,
  ["session.focus_block"] = function(a) at = a.block_id end,
}
_G.rex = setmetatable({
  call = function(m, a) return api[m] and api[m](a or {}) end,
  action = function(d) acts[d.name] = d.run end, bind = function(k, v) binds[k] = v end,
  session = setmetatable({ describe_block = function(a) return { block = { window_id = place[a.block_id][2] } } end }, { __index = function() return nothing end }),
}, { __index = function() return nothing end })
local function load() dofile(dot .. "/rex/init.lua") end
local function press(k) local f = binds[k]; f = type(f) == "string" and acts[f] or f; f({ session_id = place[at][1], block_id = at, client_id = "c", origin = "key" }) return at end
load()
eq("A, nothing visited: another agent", press("ctrl+b>shift+a"), "a2")
eq("A again flips back", press("ctrl+b>shift+a"), "a1")
press("ctrl+l"); at = "sh1"; eq("A after ctrl+l to the shell beside it", press("ctrl+b>shift+a"), "a1")
press("ctrl+b>j"); at = "sh1"; eq("A after prefix+j to the shell beside it", press("ctrl+b>shift+a"), "a1")
press("ctrl+b>shift+a"); press("ctrl+b>c"); at = "sh2"; eq("A from a shell in another session", press("ctrl+b>shift+a"), "a2")
load(); eq("A after a config reload", press("ctrl+b>shift+a"), "a1")
agent.a2 = nil; eq("A skips an agent that quit", press("ctrl+b>shift+a"), "a1")
os.getenv = getenv; vim.fn.delete(home, "rf")
