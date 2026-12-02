-- Fast-run harness for external bash ACTION commands (things that do work and
-- return an exit code, rather than producing a cached value).
--
-- Instead of paying ~150ms for a `bash -lc` (starship, brew shellenv, fzf,
-- completion, ...) on every action, the shell functions + env vars they need
-- are dumped ONCE into a small defs file (EXTERNAL_DEFS_DUMP in
-- ~/.dotfiles/bash/external.sh). Actions then run via a bare
-- `bash --noprofile --norc -c 'source <defs> && <command>'` (~5ms/call).
--
-- The dump is prefetched asynchronously at startup; if an action runs before
-- it lands, it's generated synchronously on first use.
local bx = require('bash_external')

local DEFS_PATH = vim.fn.stdpath('cache') .. '/bash_external_defs.sh'
-- the source of the dump: when it's newer than the dump, the dump is stale
-- (e.g. a renamed file in external.sh would otherwise break actions for 24h)
local SRC_PATH = vim.fn.fnamemodify(vim.fn.resolve(vim.fn.stdpath('config')) .. '/../bash/external.sh', ':p')
local ready = false
local pending = {}

local function stale()
    local dump, src = vim.uv.fs_stat(DEFS_PATH), vim.uv.fs_stat(SRC_PATH)
    if not dump then return true end
    if not src then return false end
    local s, d = src.mtime, dump.mtime
    return s.sec > d.sec or (s.sec == d.sec and s.nsec > d.nsec)
end

local function gen_async()
    vim.system({ 'bash', '-lc', 'EXTERNAL_DEFS_DUMP ' .. bx.sh(DEFS_PATH) }, function(ret)
        if ret.code == 0 then
            ready = true
        end
        local queued = pending
        pending = {}
        for _, cb in ipairs(queued) do
            vim.schedule(function() cb(ready) end)
        end
    end)
end

local function gen_sync()
    local ret = vim.system({ 'bash', '-lc', 'EXTERNAL_DEFS_DUMP ' .. bx.sh(DEFS_PATH) }):wait()
    if ret.code == 0 then
        ready = true
    end
    return ret
end

local M = {}

-- Path to the defs file, generating it synchronously if it doesn't exist yet
-- or external.sh changed since it was written (one stat per action call).
function M.path()
    if stale() then
        gen_sync()
    end
    return DEFS_PATH
end

-- Run an external bash action command in a bare bash with the defs sourced.
-- Returns the vim.system result { code, stdout, stderr }.
function M.run(expr)
    local call = 'source ' .. bx.sh(M.path()) .. ' && ' .. expr
    return vim.system({ 'bash', '--noprofile', '--norc', '-c', call }):wait()
end

-- Async variant of M.run: returns immediately and calls
-- on_done({ code, stdout, stderr }) on the main loop when the command
-- finishes (used by the markdown PDF build so the UI never blocks).
function M.run_async(expr, on_done)
    local call = 'source ' .. bx.sh(M.path()) .. ' && ' .. expr
    vim.system({ 'bash', '--noprofile', '--norc', '-c', call }, { text = true }, function(ret)
        if on_done then
            vim.schedule(function()
                on_done({ code = ret.code, stdout = ret.stdout, stderr = ret.stderr })
            end)
        end
    end)
end

function M.preload()
    -- Reuse the dumped defs file for a day instead of spawning a login shell
    -- on every nvim start.
    local st = vim.uv.fs_stat(DEFS_PATH)
    if st and not stale() and (os.time() - st.mtime.sec) < 24 * 3600 then
        ready = true
        return
    end
    vim.defer_fn(gen_async, 500)
end

function M.on_ready(cb)
    if ready then
        vim.schedule(function() cb() end)
        return
    end
    table.insert(pending, cb)
end

return M
