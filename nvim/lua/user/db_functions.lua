local M = {}

-- Markdown: markdown_generator/mdgen.py (python3, standard library), called directly.
--   build      <leader>mdo / mdp / mdw   → <name>.html (+ .pdf, .png)
--   polish     <leader>mdr / :EmailPolish → herdr agent `email` polishes the file in place (email_agent/CLAUDE.md)
--              <leader>mde               → <name>.email.html + .eml, clipboard + open draft in Outlook
--   confluence <leader>mdc               → <name>.confluence.html + attachments
-- Exit 0 + stderr = done, with warnings (missing image, bad mermaid/math): shown as
-- WARN so they're not lost behind a "done" message. Async, so the UI never freezes.
local GEN_DIR = vim.fn.resolve(vim.fn.stdpath('config')) .. '/../markdown_generator'
local MDGEN = GEN_DIR .. '/mdgen.py'

local function markdown_src(buf)
    local b = (buf and buf ~= 0) and buf or vim.api.nvim_get_current_buf()
    local src = vim.api.nvim_buf_get_name(b)
    if not src:lower():match('%.md$') then
        vim.notify('Current buffer name must end in ".md"', vim.log.levels.ERROR)
        return nil
    end
    if vim.bo[b].modified then
        vim.api.nvim_buf_call(b, function() vim.cmd('silent update') end)
    end
    return src, vim.fn.fnamemodify(src, ':r')
end

-- run `mdgen.py CMD SRC OUT ARGS…`; done_msg on success (nil = stay quiet unless warnings)
local function mdgen(cmd, src, out, args, what, done_msg)
    local argv = vim.list_extend({ 'python3', MDGEN, cmd, src, out }, args or {})
    vim.system(argv, { text = true }, vim.schedule_wrap(function(ret)
        local msg = vim.trim(ret.stderr or '')
        if ret.code ~= 0 then
            vim.notify(what .. ' failed:\n' .. (msg ~= '' and msg or 'unknown error'), vim.log.levels.ERROR)
        elseif msg ~= '' then
            vim.notify((done_msg or what .. ' done') .. '\nWarnings:\n' .. msg, vim.log.levels.WARN)
        elseif done_msg then
            vim.notify(done_msg, vim.log.levels.INFO)
        end
    end))
end

-- Build <name>.html/.pdf/.png next to the buffer's .md.
--   opts.open  'html' (default) | 'pdf' | 'none'
--   opts.quiet only speak up on warnings / failure, and HTML only (the rebuild-on-save watch)
function M.markdown_build(buf, opts)
    opts = opts or {}
    buf = (buf and buf ~= 0) and buf or vim.api.nvim_get_current_buf()
    local src, out = markdown_src(buf)
    if not src then return end
    if not opts.quiet then
        vim.notify('Building ' .. vim.fn.fnamemodify(src, ':~') .. ' ...', vim.log.levels.INFO)
    end
    local args = { '--open', opts.open or 'html' }
    if opts.quiet then table.insert(args, '--html-only') end
    mdgen('build', src, out, args, 'Markdown build',
        not opts.quiet and ('Built: ' .. vim.fn.fnamemodify(out, ':~') .. '.{html,pdf,png}') or nil)
end

-- <leader>mdr / :EmailPolish [note]: `mdgen polish <file> [--lines a-b] [--note …]` → the herdr agent `email`
-- (rules: markdown_generator/email_agent/CLAUDE.md) edits the file, the buffer reloads, its reply is shown.
-- Follow-ups typed in that pane reload the buffer too. See or restart the agent: prefix+a → email.
local email_watch = {}
-- Reload the buffer whenever the agent edits its file (also for follow-ups typed in the agent pane).
-- Watches the folder: the agent saves by rename, which kills a watch on the file itself.
local function email_watch_file(path)
    if email_watch[path] then return end
    local w = vim.uv.new_fs_event()
    email_watch[path] = w
    local name = vim.fn.fnamemodify(path, ':t')
    w:start(vim.fn.fnamemodify(path, ':h'), {}, vim.schedule_wrap(function(_, fname)
        if fname and vim.fn.fnamemodify(fname, ':t') ~= name then return end
        local b = vim.fn.bufnr(path)
        if b > 0 and vim.api.nvim_buf_is_loaded(b) then vim.cmd('checktime ' .. b) end
    end))
end

function M.markdown_email_polish(opts)
    opts = opts or {}
    local src = markdown_src(0)
    if not src then return end
    vim.cmd('silent update')
    local path = vim.fn.fnamemodify(src, ':p')
    local argv = { 'python3', MDGEN, 'polish', path }
    if opts.line1 and opts.line2 then vim.list_extend(argv, { '--lines', opts.line1 .. '-' .. opts.line2 }) end
    if opts.instruction and vim.trim(opts.instruction) ~= '' then vim.list_extend(argv, { '--note', opts.instruction }) end
    email_watch_file(path)
    vim.notify('Polishing with email agent (prefix+a → email to watch) ...', vim.log.levels.INFO)
    vim.system(argv, { text = true }, vim.schedule_wrap(function(r)
        local b = vim.fn.bufnr(path)
        if b > 0 then vim.cmd('checktime ' .. b) end
        local reply, err = vim.trim(r.stdout or ''), vim.trim(r.stderr or '')
        if r.code == 0 then
            vim.notify('Email polished (u to undo, <leader>mde for Outlook)\n' .. reply, vim.log.levels.INFO)
        else
            vim.notify(err .. (reply ~= '' and ('\n' .. reply) or ''), r.code == 1 and vim.log.levels.ERROR or vim.log.levels.WARN)
        end
    end))
end

-- <leader>mde: build .eml + clipboard, and open the draft directly in Legacy Outlook if installed.
function M.markdown_email()
    local src, out = markdown_src(0)
    if not src then return end
    local has_outlook = vim.fn.isdirectory('/Applications/Microsoft Outlook.app') == 1
    vim.notify('Building email for ' .. vim.fn.fnamemodify(src, ':~') .. ' ...', vim.log.levels.INFO)
    mdgen('email', src, out, has_outlook and { '--open' } or {}, 'Email build',
        has_outlook
            and ('Outlook draft opened (+ clipboard): ' .. vim.fn.fnamemodify(out, ':~') .. '.eml')
            or ('Email copied (Cmd+V) + ' .. vim.fn.fnamemodify(out, ':~') .. '.eml'))
end

-- <leader>mdc: Confluence storage format for the Confluence skill to publish.
function M.markdown_confluence()
    local src, out = markdown_src(0)
    if not src then return end
    mdgen('confluence', src, out, {}, 'Confluence build',
        'Confluence: ' .. vim.fn.fnamemodify(out, ':~') .. '.confluence.html (+ .json, attachments in .confluence/)')
end

function M.markdown_open() M.markdown_build(0, { open = 'html' }) end
function M.markdown_open_pdf() M.markdown_build(0, { open = 'pdf' }) end

-- Rebuild on every :w (nothing is opened, so the browser tab just needs a
-- Cmd+R). Buffer-local; toggled by <leader>mdw or the winbar's live segment.
local watch_group = vim.api.nvim_create_augroup('user_markdown_watch', { clear = true })
function M.markdown_watching(buf)
    buf = (buf and buf ~= 0) and buf or vim.api.nvim_get_current_buf()
    return #vim.api.nvim_get_autocmds({ group = watch_group, buffer = buf }) > 0
end

function M.markdown_watch_toggle()
    local buf = vim.api.nvim_get_current_buf()
    if M.markdown_watching(buf) then
        vim.api.nvim_clear_autocmds({ group = watch_group, buffer = buf })
        vim.notify('Markdown: rebuild on save OFF', vim.log.levels.INFO)
    else
        vim.api.nvim_create_autocmd('BufWritePost', {
            group = watch_group,
            buffer = buf,
            callback = function(ev) M.markdown_build(ev.buf, { open = 'none', quiet = true }) end,
        })
        vim.notify('Markdown: rebuild on save ON, HTML only (refresh the browser after :w; mdp for the PDF)', vim.log.levels.INFO)
        M.markdown_build(buf, { open = 'html' })
    end
    vim.cmd('redrawstatus!')   -- also repaints the winbar's live segment
end

function M.search_parent_from_buffer()
    local abs = vim.fn.expand('%:p')
    abs = tostring(abs)

    local function find_special_root(path)
        -- nvim config files (resolve() follows the ~/.config/nvim -> dotfiles
        -- symlink, matching the fully-resolved buffer paths).
        local config_dir = vim.fn.resolve(vim.fn.stdpath('config'))
        if vim.startswith(path, config_dir .. '/') then
            return config_dir .. '/'
        end
        local rules = { 'cpp_directory', 'server_directory', 'java_directory' }
        for _, pat in ipairs(rules) do
            local _, e = string.find(path, pat, 1, true)
            if e then
                return string.sub(path, 1, e) .. '/'
            end
        end
        return nil
    end

    local special = find_special_root(abs)
    local cwd = special and special or vim.fn.fnamemodify(abs, ':h')
    cwd = tostring(cwd)
    if not cwd:match('/$') then cwd = cwd .. '/' end

    local ok_db, user_telescope = pcall(require, 'user.telescope')
    if not ok_db then
        vim.notify('user.telescope', vim.log.levels.ERROR)
        return
    end
    user_telescope.live_multigrep({ cwd = cwd })
end

return M
