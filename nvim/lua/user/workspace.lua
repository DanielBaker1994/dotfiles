-- Workspace resolution shared by cd.lua, session.lua and jira.lua.
--
-- The workspace is resolved from the directory nvim was LAUNCHED from —
-- never from getcwd() (mutated by :cd) or the open buffer:
--   1. any top-level folder under ~/jira/<name> (or any configured root with
--      children=true), e.g. ~/jira/foldersample from ~/jira/foldersample/a/b
--   2. a configured single-repo root containing the launch dir (e.g. ~/.dotfiles)
--   3. the launch dir itself (no entry -> not a configured workspace)
--
-- Roots come from bash/external.sh NVIM_CD_TARGETS.
-- Jira prefix (used only by lua/user/jira.lua for :Jira URLs) is cached in
-- lua/user/jira_prefix.lua (gitignored, machine-local).
local M = {}

local cd_targets = require('bash_external.cd_targets')

-- Captured at load, so this module must be required at startup (it is, via
-- after/plugin/session.lua) — before a session restore can :cd elsewhere.
M.launch_cwd = vim.fn.resolve(vim.uv.cwd())

local prefix_file = vim.fn.stdpath('config') .. '/lua/user/jira_prefix.lua'
local jira_prefix = nil

-- A valid prefix is the bare Jira project key (e.g. "JT"): no ticket numbers,
-- no dashes, no whitespace.
local function valid_prefix(val)
    return type(val) == 'string' and val ~= '' and not val:match('[%s%-]')
end

-- Cached Jira prefix, or nil if never set (or set to an invalid value, e.g. a
-- full ticket like "JT-1234"). Never prompts.
function M.jira_prefix()
    if jira_prefix == nil then
        local ok, val = pcall(dofile, prefix_file)
        if ok and valid_prefix(val) then
            jira_prefix = val
        end
    end
    return jira_prefix
end

-- Cached Jira prefix, prompting (and caching to disk) if unset/invalid.
-- Returns nil if unset and no UI to prompt in (headless) or input is empty.
function M.ensure_jira_prefix()
    if M.jira_prefix() or #vim.api.nvim_list_uis() == 0 then
        return jira_prefix
    end
    while true do
        local val = vim.trim(vim.fn.input('Jira ticket prefix (e.g. JT): '))
        if val == '' then
            return nil
        end
        if valid_prefix(val) then
            vim.fn.writefile({ 'return ' .. string.format('%q', val) }, prefix_file)
            jira_prefix = val
            return val
        end
        vim.notify('Jira prefix must be the project key only, e.g. "JT" (not a ticket like "' .. val .. '")',
            vim.log.levels.WARN)
    end
end

-- Resolve a top-level child workspace under a container root (e.g. ~/jira/<name>).
local function child_workspace(root, dir)
    if vim.startswith(dir, root .. '/') then
        local seg = dir:sub(#root + 2):match('^[^/]+')
        if seg and seg ~= '' then
            local top = vim.fn.resolve(root .. '/' .. seg)
            if vim.fn.isdirectory(top) == 1 then
                return top
            end
        end
    end
    return root
end

-- Returns (workspace_dir, entry) for `dir` (default: launch dir). entry is
-- the matched NVIM_CD_TARGETS root (or implicit ~/jira root), or nil outside.
function M.resolve(dir)
    dir = vim.fn.resolve(dir or M.launch_cwd):gsub('/$', '')
    local jira_root = vim.fn.resolve(vim.fn.expand('~/jira')):gsub('/$', '')
    local config = cd_targets.get()
    if config and config.roots then
        for _, r in ipairs(config.roots) do
            local root = vim.fn.resolve(vim.fn.expand(r.root)):gsub('/$', '')
            local inside = dir == root or vim.startswith(dir, root .. '/')
            if inside and vim.fn.isdirectory(root) == 1 then
                if r.children or root == jira_root then
                    return child_workspace(root, dir), r
                end
                return root, r
            end
        end
    end
    -- Fallback so ~/jira/<folder> works immediately even before async NVIM_CD_TARGETS loads.
    if vim.fn.isdirectory(jira_root) == 1 and (dir == jira_root or vim.startswith(dir, jira_root .. '/')) then
        return child_workspace(jira_root, dir), { root = jira_root, children = true, targets = {} }
    end
    return dir, nil
end

-- Validate the workspace: launch dir is inside ~/jira or a configured root.
-- Returns (workspace_dir, entry) on success, nil (with a notification) otherwise.
function M.check()
    local ws, entry = M.resolve()
    if not entry then
        vim.notify('Workspace: ' .. M.launch_cwd .. ' is not inside ~/jira or a configured root (NVIM_CD_TARGETS)',
            vim.log.levels.WARN)
        return nil
    end
    return ws, entry
end

return M
