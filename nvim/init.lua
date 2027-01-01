local fn = vim.fn

vim.g.mapleader = ' '
vim.o.shellcmdflag = '-lc'

-- :terminal starts bash/zsh as a LOGIN shell so it reads ~/.zprofile+~/.zshrc
-- (or ~/.bash_profile) by itself — no manual `source` and nothing typed into
-- the terminal after it opens.
if vim.o.shell:match('bash$') or vim.o.shell:match('zsh$') then
    vim.o.shell = vim.o.shell .. ' --login'
end

vim.g.maplocalleader = ' '
-- Options
vim.opt.relativenumber = false
vim.opt.number = true
vim.opt.smartindent = true
vim.opt.termguicolors = true
vim.o.guicursor = "n-v-c-sm:block,i-ci-ve:ver25,r-cr-o:hor20,a:blinkwait700-blinkoff400-blinkon250-Cursor/lCursor"
vim.o.ttimeoutlen = 0
-- Short wait for multi-key mappings (default 1000ms).
vim.o.timeoutlen = 300
vim.o.tabstop = 4
vim.o.expandtab = true
vim.o.softtabstop = 4
vim.o.shiftwidth = 4


vim.opt.mouse = 'a'
vim.opt.showmode = false
-- System clipboard for y/d/p — only when a clipboard tool is reachable, so a
-- yank can never raise a blocking "Press ENTER" provider error.
local clipboard_ok = false
for _, tool in ipairs({ 'pbcopy', 'wl-copy', 'xclip', 'xsel', 'win32yank.exe' }) do
    if vim.fn.executable(tool) == 1 then
        clipboard_ok = true
        break
    end
end
if clipboard_ok then
    vim.opt.clipboard = 'unnamedplus'
end



vim.opt.breakindent = true
vim.opt.undofile = true
vim.opt.swapfile = true
vim.opt.updatetime = 1000
-- Delete stale swaps (older than the file) without prompting; nvim's built-in
-- W325 handler already auto-edits swaps owned by a running nvim process.
vim.api.nvim_create_autocmd('SwapExists', {
    callback = function()
        local swap = vim.v.swapname
        if vim.fn.getftime(swap) < vim.fn.getftime(vim.fn.expand('<afile>:p')) then
            vim.fn.delete(swap)
            vim.v.swapchoice = 'e'
        end
    end,
})
vim.opt.ignorecase = true
vim.opt.smartcase = true
-- Eliminate "save buffer?" prompts: buffers can be abandoned, all real
-- buffers are written automatically before switching/quitting, and unnamed
-- scratch buffers are wiped rather than prompted about.
vim.opt.hidden = true
vim.opt.autowrite = true
vim.opt.autowriteall = true
vim.opt.sessionoptions = { 'blank', 'buffers', 'curdir', 'folds', 'help', 'tabpages', 'winsize' }
-- Jumplist (Ctrl-O / Ctrl-I): browser-style stack, and start each instance
-- empty so ShaDa doesn't leak jumps to files from other nvim instances.
vim.opt.jumpoptions = 'stack,view'
vim.api.nvim_create_autocmd('VimEnter', {
    group = vim.api.nvim_create_augroup('user-clearjumps', { clear = true }),
    callback = function() vim.cmd('clearjumps') end,
})
-- Autosave, but never over a file something else (Claude, git) changed since it was read: unedited buffers reload, edited ones warn.
local autowrite = vim.api.nvim_create_augroup('user-autowrite', { clear = true })
local function disk_stamp(buf)
    local st = vim.uv.fs_stat(vim.api.nvim_buf_get_name(buf))
    return st and string.format('%d.%d.%d', st.mtime.sec, st.mtime.nsec, st.size) or ''
end
vim.opt.autoread = true
vim.api.nvim_create_autocmd({ 'BufReadPost', 'BufNewFile', 'BufWritePost' }, {
    group = autowrite,
    callback = function(ev) vim.b[ev.buf].disk_stamp = disk_stamp(ev.buf) end,
})
vim.api.nvim_create_autocmd({ 'FocusGained', 'BufEnter', 'CursorHold' }, {
    group = autowrite,
    callback = function()
        if vim.fn.getcmdwintype() ~= '' then return end
        for _, buf in ipairs(vim.api.nvim_list_bufs()) do
            if vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].buftype == '' and not vim.bo[buf].modified
                and vim.b[buf].disk_stamp and vim.b[buf].disk_stamp ~= disk_stamp(buf) then
                vim.cmd('silent! checktime ' .. buf)
                vim.b[buf].disk_stamp = disk_stamp(buf) -- by hand: events don't fire inside an autocmd
            end
        end
    end,
})
vim.api.nvim_create_autocmd({ 'BufLeave', 'FocusLost', 'CursorHold', 'CursorHoldI' }, {
    group = autowrite,
    callback = function()
        local buf = vim.api.nvim_get_current_buf()
        if vim.bo[buf].buftype == '' and vim.api.nvim_buf_get_name(buf) ~= ''
            and vim.bo[buf].modified then
            local now = disk_stamp(buf)
            if now ~= '' and now ~= vim.b[buf].disk_stamp then
                if vim.b[buf].disk_warned ~= now then
                    vim.b[buf].disk_warned = now
                    vim.notify('Not autosaved: ' .. vim.fn.expand('%:.') .. ' changed on disk. :e! = take the disk version, :w! = keep yours', vim.log.levels.WARN)
                end
                return
            end
            vim.cmd('silent! update')
            if not vim.bo[buf].modified then vim.b[buf].disk_stamp = disk_stamp(buf) end
        end
    end,
})
vim.opt.signcolumn = 'yes'
vim.opt.splitright = true
vim.opt.splitbelow = true
vim.opt.list = true
vim.opt.listchars = { tab = '» ', trail = '·', nbsp = '␣' }
vim.cmd [[set notermsync]]
vim.opt.inccommand = 'split'
vim.opt.cursorline = true
vim.opt.scrolloff = 10
vim.opt.hlsearch = true
vim.opt.laststatus = 2

local function lualine_file_path()
    local ok, text = pcall(function()
        local winid = vim.g.actual_curwin and tonumber(vim.g.actual_curwin) or vim.api.nvim_get_current_win()
        local buf = vim.api.nvim_win_get_buf(winid)
        local bo = vim.bo[buf]

        if bo.buftype == 'terminal' then
            return '[terminal]'
        end

        if bo.filetype == 'oil' then
            return '[oil]'
        end

        local name = vim.api.nvim_buf_get_name(buf)
        if name == '' then
            return '[No Name]'
        end

        return vim.fn.fnamemodify(name, ':~')
    end)

    return ok and text or ''
end

local function lualine_cwd()
    local ok, dir = pcall(function()
        local winid = vim.g.actual_curwin and tonumber(vim.g.actual_curwin) or vim.api.nvim_get_current_win()
        local winnr = vim.fn.win_id2win(winid)
        local tabnr = vim.api.nvim_tabpage_get_number(vim.api.nvim_win_get_tabpage(winid))
        return vim.fn.fnamemodify(vim.fn.getcwd(winnr, tabnr), ':~')
    end)

    return ok and dir or ''
end

local function lualine_folder_icon()
    local ok, icons = pcall(require, 'mini.icons')
    if not ok then
        return '󰉋'
    end
    local winid = vim.g.actual_curwin and tonumber(vim.g.actual_curwin) or vim.api.nvim_get_current_win()
    local winnr = vim.fn.win_id2win(winid)
    local tabnr = vim.api.nvim_tabpage_get_number(vim.api.nvim_win_get_tabpage(winid))
    return icons.get('directory', vim.fn.getcwd(winnr, tabnr))
end

-- Delete/change/paste-over never touch the clipboard: d/D/c/C/x/X (normal and
-- visual) go to the black-hole register, and visual p replaces the selection
-- without yanking it. Only y (and visual d/x, a real cut) yank to the system clipboard. (s/S are left
-- alone: mini.surround owns the s-prefixed mappings in this config.)
if clipboard_ok then
    vim.keymap.set('n', 'p', '"+p', { noremap = true, silent = true })
end
vim.keymap.set('v', 'p', 'P', { noremap = true, silent = true })
for _, k in ipairs({ 'D', 'c', 'C', 'X' }) do
    vim.keymap.set({ 'n', 'v' }, k, '"_' .. k, { noremap = true, silent = true })
end
-- d/x: black-hole in normal mode, but visual d/x cut to the clipboard.
for _, k in ipairs({ 'd', 'x' }) do
    vim.keymap.set('n', k, '"_' .. k, { noremap = true, silent = true })
end

-- Half-page scroll keeps the cursor centred.
vim.keymap.set('n', '<C-d>', '<C-d>zz', { noremap = true, silent = true })
vim.keymap.set('n', '<C-u>', '<C-u>zz', { noremap = true, silent = true })


local lazypath = fn.stdpath('data') .. '/lazy/lazy.nvim'
if not vim.loop.fs_stat(lazypath) then
    fn.system({ 'git', 'clone', '--filter=blob:none', 'https://github.com/folke/lazy.nvim.git', '--branch=stable',
        lazypath })
end
vim.opt.rtp:prepend(lazypath)

-- Guard so a <leader>rl reload doesn't re-invoke lazy.setup (which would just
-- warn "Re-sourcing your config is not supported"). On reload the plugins are
-- already loaded; only options/keymaps/autocmds/user modules get re-applied.
if not vim.g.lazy_did_setup then
    require('lazy').setup({
        {
            'stevearc/oil.nvim',
            dependencies = "nvim-mini/mini.icons",
            config = function()
                require("oil").setup({
                    default_file_explorer = true,
                    keymaps = {
                        ["<C-u>"] = { "actions.parent", mode = "n" },
                        ["<C-h>"] = false,
                        ["<C-l>"] = false,
                        ["gr"] = "actions.refresh",
                        ["<leader>yp"] = "actions.yank_entry",
                    }
                })
            end,
        },
        'farmergreg/vim-lastplace',
        {
            'cosminadrianpopescu/vim-sql-workbench',
            cmd = {
                'SWSqlBufferConnect', 'SWSqlExecuteCurrent', 'SWSqlExecuteSelected',
                'SWSqlExecuteAll', 'SWDbExplorer', 'SWSqlBufferDisconnect',
            },
            config = function()
                -- this  sqlwbconsole.sh file ships with sql work bench, it is the script to launch the app
                vim.g.sw_exe = 'sqlwbconsole.sh'
                vim.g.sw_config_dir = vim.fn.stdpath('config') .. '/sqlworkbench'
                vim.g.sw_cache = vim.fn.stdpath('cache') .. '/sw'
                -- vim.g.sw_tmp = '/tmp'
            end,
        },
        {
            'nvim-lualine/lualine.nvim',
            dependencies = { 'nvim-tree/nvim-web-devicons' },
            config = function()
                require('lualine').setup({
                    options = {
                        globalstatus = false,
                        disabled_filetypes = {
                            statusline = { 'TelescopePrompt' },
                            winbar = { 'TelescopePrompt', 'TelescopeResults', 'TelescopePreviewer' },
                        },
                    },
                    sections = {
                        lualine_a = { 'mode' },
                        lualine_b = { 'branch' },
                        lualine_c = {
                            {
                                lualine_file_path,
                                color = 'LualineCwd',
                                separator = '',
                            },
                            {
                                'filetype',
                                icon_only = true,
                                separator = { left = ' ' },
                            },
                        },
                        lualine_x = {
                            {
                                lualine_cwd,
                                color = 'LualineCwd',
                            },
                            {
                                lualine_folder_icon,
                                color = 'LualineCwd',
                                separator = { left = ' ' },
                            },
                        },
                        lualine_y = {},
                        lualine_z = {},
                    },
                    inactive_sections = {
                        lualine_a = {},
                        lualine_b = {},
                        lualine_c = {
                            {
                                lualine_file_path,
                                color = 'LualineCwd',
                                separator = '',
                            },
                            {
                                'filetype',
                                icon_only = true,
                                separator = { left = ' ' },
                            },
                        },
                        lualine_x = {
                            {
                                lualine_cwd,
                                color = 'LualineCwd',
                            },
                            {
                                lualine_folder_icon,
                                color = 'LualineCwd',
                                separator = { left = ' ' },
                            },
                        },
                        lualine_y = {},
                        lualine_z = {},
                    },
                    tabline = {},
                    extensions = {},
                })
            end,
        },
        {
            'HakonHarnes/img-clip.nvim',
            config = function()
                require('img-clip').setup()
            end,
        },
        {
            '3rd/image.nvim',
            opts = {
                rocks = {
                    enabled = false
                }
            },
            config = function()
                require("image").setup({
                    integrations = {
                        markdown = {
                            only_render_image_at_cursor = true,
                            max_width = 20,
                            max_height = 20,
                        }
                    }
                })
                require('user.bgimage').setup()
            end,
        },
        'tpope/vim-fugitive',
        {
            -- Interactive git history: commit list panel + diffs.
            -- In the panel: <CR> opens a commit diff, <tab>/<s-tab> cycle,
            -- <C-d> opens the commit in its own Diffview, y yanks the hash,
            -- g! opens the options panel to change git-log filters on the fly.
            -- q closes every Diffview tab at once, back to the file you were on.
            'sindrets/diffview.nvim',
            cmd = { 'DiffviewOpen', 'DiffviewFileHistory' },
            opts = function()
                local function close_all()
                    local lib = require('diffview.lib')
                    for i = #lib.views, 1, -1 do
                        local view = lib.views[i]
                        view:close()
                        lib.dispose_view(view)
                    end
                end
                local maps = { { 'n', 'q', close_all, { desc = 'Close Diffview' } } }
                -- History panel: moving the cursor shows that commit, no <CR>.
                local actions = require('diffview.actions')
                local history = vim.list_extend({
                    { 'n', 'j', actions.select_next_entry, { desc = 'Show next commit' } },
                    { 'n', 'k', actions.select_prev_entry, { desc = 'Show previous commit' } },
                    { 'n', '<down>', actions.select_next_entry, { desc = 'Show next commit' } },
                    { 'n', '<up>', actions.select_prev_entry, { desc = 'Show previous commit' } },
                }, maps)
                return { keymaps = { view = maps, file_panel = maps, file_history_panel = history } }
            end,
        },
        {
            'lewis6991/gitsigns.nvim',
            event = { 'BufReadPre', 'BufNewFile' },
            opts = {},
        },
        { 'numToStr/Comment.nvim',                    config = function() require('Comment').setup() end },
        {
            'folke/todo-comments.nvim',
            dependencies = { 'nvim-treesitter/nvim-treesitter' },
            config = function() require('todo-comments').setup() end,
        },
        {
            'RRethy/vim-illuminate',
            config = function()
                require('illuminate').configure({ under_cursor = true })
            end,
        },
        {
            'szw/vim-maximizer',
            keys = {
                { '<C-w>z', '<cmd>MaximizerToggle<CR>', desc = 'Zoom current window (toggle)' },
            },
        },
        {
            'folke/which-key.nvim',
            config = function()
                require('which-key').setup()
                require('which-key').add({
                    { '<leader>s', group = 'Search' },
                    { '<leader>g', group = 'Git' },
                    { '<leader>d', group = 'Diagnostics / Dotfiles' },
                    { '<leader>m', group = 'Markdown / Messages' },
                    { '<leader>p', group = 'Paste / Parent' },
                    { '<leader>y', group = 'Yank' },
                    { '<leader>c', group = 'Code / Config' },
                    { '<leader>r', group = 'Reload' },
                })
            end
        },
        {
            'nvim-telescope/telescope.nvim',
            dependencies = { 'nvim-lua/plenary.nvim' },
            config = function()
                local telescope = require('telescope')
                local telescope_actions = require('telescope.actions')
                local telescope_layout = require('telescope.actions.layout')
                telescope.setup({
                    defaults = {
                        mappings = {
                            i = {
                                ['<M-p>'] = telescope_layout.toggle_preview,
                                ['<C-l>'] = telescope_layout.cycle_layout_next,
                                -- recall earlier prompts (shared across all
                                -- pickers; saved in stdpath('data')/telescope_history)
                                ['<C-Up>'] = telescope_actions.cycle_history_prev,
                                ['<C-Down>'] = telescope_actions.cycle_history_next,
                            },
                            n = {
                                ['<Esc>'] = {
                                    telescope_actions.close,
                                    type = 'action',
                                    opts = { nowait = true },
                                },
                                ['<M-p>'] = telescope_layout.toggle_preview,
                                ['<C-l>'] = telescope_layout.cycle_layout_next,
                            },
                        },
                        -- filename first so the name survives a narrow list;
                        -- also much cheaper than "smart" on big result sets
                        path_display = { 'filename_first' },
                        -- flex: side-by-side when wide, preview stacked
                        -- full-width on top when narrower than flip_columns.
                        -- preview_cutoff = 0 so the preview never silently
                        -- vanishes (default hides it under 120 cols).
                        layout_strategy = 'flex',
                        layout_config = {
                            width = 0.95,
                            height = 0.95,
                            flex = { flip_columns = 160 },
                            horizontal = { preview_width = 0.55, preview_cutoff = 0 },
                            vertical = { preview_height = 0.6, preview_cutoff = 0 },
                        },
                        cycle_layout_list = { 'horizontal', 'vertical' },
                        dynamic_preview_title = true,
                        -- keep the last 10 pickers (prompt + results) so
                        -- <leader>sR can reopen any of them, not just the last
                        cache_picker = { num_pickers = 10 },
                        history = { limit = 500 },
                    },
                    pickers = {
                        find_files = { follow = true },
                    },
                    extensions = { ['ui-select'] = require('telescope.themes').get_dropdown({ layout_config = { width = 0.92, height = 0.5, anchor = 'W', anchor_padding = 1 } }) }
                })
                pcall(telescope.load_extension, 'fzf')
                pcall(telescope.load_extension, 'ui-select')

                -- Wrap long lines in the preview: the grep previewer puts the
                -- cursor at column 0 of the match line, so with nowrap a
                -- match far right on a long line is off-screen.
                vim.api.nvim_create_autocmd('User', {
                    group = vim.api.nvim_create_augroup('user-telescope-preview', { clear = true }),
                    pattern = 'TelescopePreviewerLoaded',
                    callback = function() vim.wo.wrap = true end,
                })
            end,
        },
        'nvim-telescope/telescope-ui-select.nvim',
        { 'nvim-telescope/telescope-fzf-native.nvim', build = 'make',                                    cond = vim.fn.executable('make') == 1 },
        'nvim-pack/nvim-spectre',
        {
            "saghen/blink.cmp",
            tag = "v1.0.0",
            dependencies = { "rafamadriz/friendly-snippets", "L3MON4D3/LuaSnip" },
        },
        {
            "L3MON4D3/LuaSnip",
            build = "make install_jsregexp",
            config = function()
                require('luasnip.loaders.from_vscode').lazy_load()
            end,
        },
        {
            'neovim/nvim-lspconfig',
            dependencies = {
                'williamboman/mason.nvim',
                'williamboman/mason-lspconfig.nvim',
                'WhoIsSethDaniel/mason-tool-installer.nvim',
                "saghen/blink.cmp",

                'j-hui/fidget.nvim',
            },
            event = { 'BufReadPre', 'BufNewFile' },
            config = function()
                require('mason').setup()
                require('mason-tool-installer').setup({
                    ensure_installed = { 'stylua', 'lua_ls', 'shellcheck', 'bash-language-server', 'pyright', 'clangd', 'lua-language-server', --[[ 'harper-ls' ]] },
                    -- Registry refresh + installs hit the network (slow/hanging on a
                    -- locked-down work network); keep them off the startup path.
                    start_delay = 5000,
                    auto_update = false,
                })

                local capabilities = vim.lsp.protocol.make_client_capabilities()
                local ok_blink, blink_cmp = pcall(require, 'blink.cmp')
                if ok_blink and blink_cmp.get_lsp_capabilities then
                    capabilities = blink_cmp.get_lsp_capabilities(capabilities)
                end
                vim.lsp.config['*'] = { capabilities = capabilities }

                vim.lsp.config.bashls = {
                    cmd = { 'bash-language-server', 'start' },
                    filetypes = { 'sh', 'bash', 'zsh' },
                }
                vim.lsp.enable 'bashls'

                vim.lsp.config['pyright'] = {
                    cmd = { 'pyright-langserver', '--stdio' },
                    filetypes = { 'python' },
                    settings = {
                        inlayHints = {
                            enabled = true,
                            inline = true,
                        },
                        python = { analysis = { typeCheckingMode = 'basic' } }
                    },
                }
                vim.lsp.enable('pyright')

                local ok_neodev, neodev = pcall(require, 'neodev')
                if ok_neodev then
                    neodev.setup({})
                end

                vim.lsp.config('lua_ls', {
                    on_init = function(client)
                        if client.workspace_folders then
                            local path = client.workspace_folders[1].name
                            if
                                path ~= vim.fn.stdpath('config')
                                and (vim.uv.fs_stat(path .. '/.luarc.json') or vim.uv.fs_stat(path .. '/.luarc.jsonc'))
                            then
                                return
                            end
                        end
                        client.config.settings.Lua = vim.tbl_deep_extend('force', client.config.settings.Lua, {
                            runtime = {
                                version = 'LuaJIT',
                                path = {
                                    'lua/?.lua',
                                    'lua/?/init.lua',
                                },
                            },
                            workspace = {
                                checkThirdParty = false,
                                library = {
                                    vim.env.VIMRUNTIME,
                                    '${3rd}/luv/library',
                                    '${3rd}/busted/library'
                                }
                            }
                        })
                    end,
                    settings = {
                        Lua = { hint = { enable = true } }
                    }
                })
                vim.lsp.enable('lua_ls')

                vim.lsp.config['clangd'] = {
                    cmd = { 'clangd', '--background-index', '--clang-tidy', '--query-driver=clang++' },
                    settings = {
                        clangd = {
                            inlayHints = {
                                enabled = true,
                                inline = true,
                            },
                        },
                    },
                    filetypes = { 'c', 'cpp', 'objc', 'objcpp' },
                }
                vim.lsp.enable('clangd')

                -- vim.lsp.config['harper_ls'] = {
                --     cmd = { 'harper-ls', '--stdio' },
                --     filetypes = { 'text', 'txt', 'md', 'markdown' },
                --     settings = {
                --         ["harper-ls"] = {},
                --     },
                -- }
                -- vim.lsp.enable('harper_ls')

                vim.api.nvim_create_autocmd('BufWritePre', {
                    pattern = { '**.bash', '**.sh', '**.bashrc', '**.bash_profile', '**.zsh', '**.zshrc', '**.zprofile', '**.zshenv' },
                    desc = 'Format shell scripts on save',
                    callback = function()
                        vim.lsp.buf.format()
                    end,
                })

                vim.api.nvim_create_autocmd('BufWritePre', {
                    pattern = '*.lua',
                    desc = 'Format Lua on save',
                    callback = function()
                        vim.lsp.buf.format()
                    end,
                })

                -- vim.api.nvim_create_autocmd('BufWritePre', {
                --     pattern = { '*.cpp', '*.h' },
                --     desc = 'Format C/C++ on save',
                --     callback = function()
                --         vim.lsp.buf.format()
                --     end,
                -- })
            end,
        },
        'folke/neodev.nvim',
        {
            'echasnovski/mini.nvim',
            config = function()
                require('mini.ai').setup({ n_lines = 500 })
                require('mini.surround').setup()
            end,
        },
        {
            'folke/tokyonight.nvim',
            name = 'tokyonight',
            priority = 1000,
            opts = { style = 'night', transparent = true, styles = { sidebars = 'transparent', floats = 'dark' } },
        },
        {
            'akinsho/toggleterm.nvim',
            version = '*',
            config = function()
                require('toggleterm').setup({
                    direction = 'horizontal',
                    size = 15,
                    shade_terminals = false,
                })
                local Terminal = require('toggleterm.terminal').Terminal
                -- Inside Rex: zoom our pane while lazygit is open, restore on close.
                local pane = vim.env.REX_BLOCK
                local in_rex = pane and pane ~= ''
                local function rex_zoom(on)
                    vim.system({ 'rex', 'zoom', pane, on and '--on' or '--off' })
                end
                local git_sh = vim.fn.expand('~/.dotfiles/rex/git.sh')
                local lazygit = Terminal:new({
                    cmd = git_sh .. ' ui',
                    direction = 'float',
                    float_opts = { border = 'curved' },
                    on_open = function() if in_rex then rex_zoom(true) end end,
                    on_close = function() if in_rex then rex_zoom(false) end end,
                })
                function _G.LazyGitToggle()
                    local dir = vim.fn.getcwd()
                    local ok_oil, oil = pcall(require, 'oil')
                    if ok_oil then
                        local d = oil.get_current_dir(0)
                        if d and d ~= '' then
                            dir = d
                        end
                    end
                    local buf_dir = vim.fn.expand('%:p:h')
                    if buf_dir ~= '' and vim.fn.isdirectory(buf_dir) == 1 then
                        dir = buf_dir
                    end
                    lazygit.cmd = string.format('%s ui %s', vim.fn.shellescape(git_sh), vim.fn.shellescape(dir))
                    lazygit.dir = dir
                    lazygit:toggle()
                end

                vim.keymap.set('n', '<leader>lg', _G.LazyGitToggle, { desc = 'Toggle LazyGit' })
            end,
        },
        {
            'folke/flash.nvim',
            config = function()
                require("flash").setup()
                vim.api.nvim_set_hl(0, "FlashLabel", { fg = "#EEF5FF", bg = "#A25772", bold = true })
            end,
        },
        {
            'nvim-tree/nvim-web-devicons',
            config = function()
                require('nvim-web-devicons').setup({
                    override = {
                        log = {
                            icon = "",
                            color = "#b07219",
                            name = "log",
                        },
                    },
                })
            end,
        },
        {
            'folke/noice.nvim',
            dependencies = { "MunifTanjim/nui.nvim", "rcarriga/nvim-notify" },
            config = function()
                require("notify").setup({
                    background_colour = "#000000",
                })
                require('noice').setup({

                    views = {
                        vsplit = {
                            enter = false,
                        },
                    },

                    routes = {
                        {
                            view = "split",
                            filter = { event = "msg_show", min_height = 5 },
                        },
                        {
                            filter = {
                                event = { "msg_show", "notify" },
                                any = {
                                    { find = "E85: There is no listed buffer" },
                                    { find = "DB: Query.*$" },
                                    { find = "DB: Running query..." },
                                    { find = ".*your config is not supported with lazy.nvim.*$" },
                                    { find = ".*L,.*B written*$" },
                                    { find = "E486: Pattern not found: ?$" },
                                    { find = "E21: Cannot make changes, 'modifiable' is off" },
                                    { find = "E490: No fold found" },
                                    { find = "Already at oldest change" },
                                    { find = "; after #%d+" },
                                    { find = "; before #%d+" },
                                    { find = "^%d+ fewer lines;?" },
                                    { find = "^%d+ more lines;?" },
                                    { find = "^%d+ line lesses;?" },
                                    { find = ".*Pattern not found.*$" },
                                    { find = "^Content is not an.*$" },
                                    { find = '^%d+ lines .ed %d+ times?$' },
                                    { find = '^%d+ lines yanked$' },
                                },
                            },
                            opts = { skip = true },
                        },
                    },
                    lsp = {
                        override = {
                            ["vim.lsp.util.convert_input_to_markdown_lines"] = true,
                            ["vim.lsp.util.stylize_markdown"] = true,
                            ["cmp.entry.get_documentation"] = true,
                        },
                        signature = { enabled = true },
                        message = { enabled = true },
                        documentation = { enabled = true },
                    },
                    presets = {
                        bottom_search = true,
                        command_palette = true,
                        long_message_to_split = true,
                        inc_rename = false,
                        lsp_doc_border = true,
                    },
                })
            end,
        },
        {
            'MeanderingProgrammer/render-markdown.nvim',
            dependencies = { 'nvim-tree/nvim-web-devicons' },
            config = function()
                require('render-markdown').setup({
                    code = {
                        enabled = true,
                        render_modes = true,
                        language_icon = true,
                        language_name = true
                    },
                    document = {
                        enabled = true,
                        render_modes = true
                    },
                })
            end,
        },
        {
            'windwp/nvim-autopairs',
            config = function()
                local ok, npairs = pcall(require, 'nvim-autopairs')
                if not ok then
                    vim.notify('nvim-autopairs not found', vim.log.levels.WARN)
                    return
                end
                npairs.setup({
                    disable_filetype = { 'TelescopePrompt' },
                    enable_check_bracket_line = true,
                    ignored_next_char = '[%w%.]'
                })
                -- ``` stays ``` (no auto-closing fence); a single ` still pairs
                npairs.remove_rule('```')
                npairs.get_rules('`')[1]:with_pair(require('nvim-autopairs.conds').not_before_text('`'))
            end,
        },
        {
            'nvim-treesitter/nvim-treesitter-textobjects',
            branch = 'main',
            dependencies = { 'nvim-treesitter/nvim-treesitter' },
        },
        {
            'nvim-treesitter/nvim-treesitter',
            build = ':TSUpdate',
            branch = 'main',
            opts = {
                ensure_installed = { 'bash', 'c', 'diff', 'html', 'lua', 'luadoc', 'markdown', 'markdown_inline', 'query', 'vim', 'vimdoc' },
                auto_install = true,
                highlight = {
                    enable = true,
                    -- ruby indent rules depend on vim's regex highlighting, not treesitter
                    additional_vim_regex_highlighting = { 'ruby' },
                },
                indent = { enable = true, disable = { 'ruby' } },
            },
        },
    })
end -- if not vim.g.lazy_did_setup

-- Search highlights: tokyonight's default blue Search bg disappears over the
-- background photo. Use bold white fg on saturated dark bgs so matches stay
-- readable; the current match (CurSearch/IncSearch) is red-orange to stand out.
local function set_search_hl()
    vim.api.nvim_set_hl(0, 'Search', { fg = '#ffffff', bg = '#6d28d9', bold = true })
    vim.api.nvim_set_hl(0, 'CurSearch', { fg = '#ffffff', bg = '#c2410c', bold = true })
    vim.api.nvim_set_hl(0, 'IncSearch', { fg = '#ffffff', bg = '#c2410c', bold = true })
    -- Visual selection: a clearly lighter tokyonight blue than the default
    -- #283457 (fg untouched, so syntax colors stay). Distinct from the purple
    -- Search / orange CurSearch above.
    vim.api.nvim_set_hl(0, 'Visual', { bg = '#3d59a1' })
    -- Cursor line: faint band + bright bold line number so the row is findable.
    vim.api.nvim_set_hl(0, 'CursorLine', { bg = '#2f3652' })
    vim.api.nvim_set_hl(0, 'CursorLineNr', { fg = '#ff9e64', bold = true })
end
vim.api.nvim_create_autocmd('ColorScheme', { callback = set_search_hl })
vim.cmd.colorscheme('tokyonight-night')
set_search_hl()

vim.keymap.set('n', '<leader>pi', function()
    -- ASSET_PICTURES_DIRECTORY_GLOBAL is fetched/cached by the bash_external
    -- module (see lua/bash_external/asset_pictures_dir.lua).
    local asset_path = require('bash_external.asset_pictures_dir').get()
    if not asset_path or asset_path == '' then
        vim.notify("Failed to find directory", vim.log.levels.ERROR)
        return
    end
    asset_path = asset_path:gsub("[\n\r]", "")
    -- no name prompt: yyyy_mm_dd_HHMMSS_<4 hex>, e.g. 2026_12_03_171305_a3f9 (img-clip expands the %-codes)
    require('img-clip').paste_image({
        use_absolute_path = true,
        dir_path = asset_path,
        copy_images = true,
        prompt_for_file_name = false,
        file_name = '%Y_%m_%d_%H%M%S_' .. string.format('%04x', math.random(0, 0xffff)),
    })
end, { desc = 'Paste Images Markdown' })

local user_term_buf

local function user_term_alive(buf)
    if buf == nil or not vim.api.nvim_buf_is_valid(buf) then return false end
    if vim.api.nvim_get_option_value("buftype", { buf = buf }) ~= "terminal" then return false end
    local ok, chan = pcall(function() return vim.bo[buf].channel end)
    if not ok or not chan or chan == 0 then return false end
    return vim.fn.jobwait({ chan }, 0)[1] == -1 -- -1 = job still running
end

function _G.UserTermToggle()
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
        local buf = vim.api.nvim_win_get_buf(win)
        if vim.api.nvim_get_option_value("buftype", { buf = buf }) == "terminal" then
            vim.api.nvim_win_hide(win)
            return
        end
    end

    if not user_term_alive(user_term_buf) then
        user_term_buf = nil
    end

    vim.cmd("botright split")
    if user_term_buf then
        vim.api.nvim_win_set_buf(0, user_term_buf)
    else
        vim.cmd.term()
        user_term_buf = vim.api.nvim_get_current_buf()
    end
    vim.cmd.wincmd("J")
    vim.api.nvim_win_set_height(0, 15)
    vim.cmd("startinsert")
end

vim.keymap.set("n", "<space>to", _G.UserTermToggle, { desc = "Toggle terminal" })

vim.api.nvim_create_autocmd("TermClose", {
    group = vim.api.nvim_create_augroup("user-term-close-quit", { clear = true }),
    callback = function(args)
        if args.buf and vim.api.nvim_buf_is_valid(args.buf) then
            pcall(vim.api.nvim_buf_delete, args.buf, { force = true })
        end
        for _, b in ipairs(vim.api.nvim_list_bufs()) do
            local name = vim.api.nvim_buf_get_name(b)
            local bt = vim.bo[b].buftype
            -- Only LISTED buffers keep nvim alive. :bd unlists a buffer but
            -- leaves it registered with its name, so hidden/unlisted leftovers
            -- (the "background no-name buffer") would otherwise block the quit.
            if bt ~= "terminal" and vim.bo[b].buflisted
                and name ~= "" and not name:match("^oil://") then
                return
            end
        end
        vim.cmd("qa!")
    end,
})

-- M-hjkl resize the vim split (Rex panes: prefix+r resize mode).
local function user_smart_resize(kind)
    local vim_cmds = { up = 'resize -5', down = 'resize +5', left = 'vertical resize -5', right = 'vertical resize +5' }
    vim.cmd(vim_cmds[kind])
end

vim.keymap.set({ 'n' }, '<M-k>', function() user_smart_resize('up') end,
    { noremap = true, silent = true, desc = 'Resize up (vim split)' })
vim.keymap.set({ 'n' }, '<M-j>', function() user_smart_resize('down') end,
    { noremap = true, silent = true, desc = 'Resize down (vim split)' })
vim.keymap.set({ 'n' }, '<M-h>', function() user_smart_resize('left') end,
    { noremap = true, silent = true, desc = 'Resize left (vim split)' })
vim.keymap.set({ 'n' }, '<M-l>', function() user_smart_resize('right') end,
    { noremap = true, silent = true, desc = 'Resize right (vim split)' })

--[[
    this assume terminal is at bottom so makes sense to invert the logic
]]
vim.keymap.set({ 't' }, '<M-k>', function()
    vim.cmd('resize +5')
end, { noremap = true, silent = true, desc = 'Increase window height by 5 (terminal mode)' })

vim.keymap.set({ 't' }, '<M-j>', function()
    vim.cmd('resize -5')
end, { noremap = true, silent = true, desc = 'Decrease window height by 5 (terminal mode)' })

vim.api.nvim_create_autocmd({ "TermOpen" }, {
    group = vim.api.nvim_create_augroup("custom-term-open-source", { clear = true }),
    callback = function()
        vim.cmd(":startinsert")
        vim.opt.number = false
        vim.opt.relativenumber = false
        vim.opt_local.winbar = ''
        vim.cmd [[setlocal nocursorline]]
        -- pure black terminal background (TermNormal/NC apply to :term + toggleterm)
        vim.api.nvim_set_hl(0, 'TermNormal', { bg = '#000000' })
        vim.api.nvim_set_hl(0, 'TermNormalNC', { bg = '#000000' })
        -- env comes from the login shell itself (see vim.o.shell above) — the
        -- old chan_send of `source ~/.bash_profile` was racy and re-ran the
        -- whole profile on every terminal open.
    end,
})

vim.api.nvim_create_autocmd({ "BufEnter" }, {
    group = vim.api.nvim_create_augroup("custom-term-enter", { clear = true }),
    callback = function()
        if vim.api.nvim_get_option_value('buftype', { buf = vim.api.nvim_get_current_buf() }) == "terminal" then
            vim.cmd(":startinsert")
        end
    end,
})



-- Clean up DEAD terminal buffers only (invisible leftovers). Never delete a
-- live shell — that used to force a respawn + re-source of ~/.bash_profile on
-- the next <space>to, since ExitPre also fires when preview windows close
-- (inccommand = 'split' does that on every substitution preview).
vim.api.nvim_create_autocmd("ExitPre", {
    group = vim.api.nvim_create_augroup("custom-term-cleanup", { clear = true }), -- clear: survives <leader>rl reloads without duplicating
    pattern = "*",
    callback = function()
        for _, buf in ipairs(vim.api.nvim_list_bufs()) do
            if vim.api.nvim_get_option_value("buftype", { buf = buf }) == "terminal"
                and not user_term_alive(buf) then
                vim.api.nvim_buf_delete(buf, { force = true })
                if buf == user_term_buf then user_term_buf = nil end
            end
        end
    end,
})

-- C-h/j/k/l: move between nvim splits; at a split edge, move to the next Rex pane.
-- Pairs with rex/init.lua's vim_nav: Rex passes ctrl+hjkl through to any pane running vim,
-- so `rex focus DIR` here (no key echo) is what crosses the pane boundary, without a loop.
local nav_dir = { h = 'left', j = 'down', k = 'up', l = 'right' }
local function pane_nav(dir)
    local winnr = vim.fn.winnr()
    pcall(vim.cmd, 'wincmd ' .. dir)
    if winnr ~= vim.fn.winnr() then
        return
    end

    if vim.env.REX_BLOCK and vim.env.REX_BLOCK ~= '' then
        vim.fn.system({ 'rex', 'focus', nav_dir[dir] })
    end
end

for _, dir in ipairs({ 'h', 'j', 'k', 'l' }) do
    vim.keymap.set('n', '<C-' .. dir .. '>', function() pane_nav(dir) end)
    -- Same navigation from the built-in terminal (<space>to), so you can jump
    -- to the pane above/below/left/right just like from a normal pane.
    -- Tradeoff (requested): in the terminal shell C-h no longer acts as
    -- readline backspace and C-l no longer clears the screen — backspace still
    -- works, it sends DEL (C-?), not C-h.
    vim.keymap.set('t', '<C-' .. dir .. '>', function() pane_nav(dir) end)
end

-- Same zoom (<C-w>z) from inside a terminal so the key is consistent with
-- normal buffers. The plugin's `normal! ze` can't run from terminal mode, so
-- exit to normal mode first, toggle, then re-enter the terminal. Tradeoff: in
-- the shell C-w + z is intercepted (bash C-w alone still deletes a word).
vim.keymap.set('t', '<C-w>z', '<C-\\><C-n>:MaximizerToggle<CR>i',
    { desc = 'Zoom current window (toggle)' })
