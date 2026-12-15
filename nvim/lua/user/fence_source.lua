-- blink.cmp source: ```lang -> whole fenced block, cursor on "sample", Tab -> line after it.
-- usage: type ```ba, then Enter (or ctrl+y)
local languages = {
    'bash', 'zsh', 'sh', 'log', 'text', 'suggestion', 'diff', 'file',
    'json', 'yaml', 'toml', 'xml', 'html', 'css', 'csv', 'ini',
    'python', 'lua', 'vim', 'javascript', 'js', 'typescript', 'sql',
    'c', 'cpp', 'java', 'go', 'rust', 'swift', 'ruby', 'powershell',
    'dockerfile', 'makefile', 'markdown', 'mermaid', 'dot', 'd2',
}

local source = {}

function source.new() return setmetatable({}, { __index = source }) end

function source:get_trigger_characters() return { '`' } end

local function fences(from, to)
    local n = 0
    for _, l in ipairs(vim.api.nvim_buf_get_lines(0, from, to, false)) do
        if l:match('^%s*```') then n = n + 1 end
    end
    return n
end

function source:get_completions(ctx, callback)
    local row, col = ctx.cursor[1], ctx.cursor[2]
    local before = ctx.line:sub(1, col)
    local indent, typed = before:match('^(%s*)```([%w_+-]*)$')
    local items = {}
    -- only an opening fence without a partner: not a closing ``` or an existing block
    if indent and ctx.line:sub(col + 1) == '' and fences(0, row - 1) % 2 == 0 and fences(row, -1) % 2 == 0 then
        local langs = vim.list_slice(languages)
        -- an unknown language is offered as typed
        local known = vim.iter(langs):any(function(l) return vim.startswith(l, typed) end)
        if not known then table.insert(langs, 1, typed) end
        for i, lang in ipairs(langs) do
            items[i] = {
                label = lang,
                kind = require('blink.cmp.types').CompletionItemKind.Snippet,
                insertTextFormat = vim.lsp.protocol.InsertTextFormat.Snippet,
                textEdit = {
                    newText = '```' .. lang .. '\n${1:sample}\n```\n$0',
                    range = {
                        start = { line = row - 1, character = #indent },
                        ['end'] = { line = row - 1, character = col },
                    },
                },
            }
        end
    end
    callback({ items = items, is_incomplete_forward = true, is_incomplete_backward = true })
end

return source
