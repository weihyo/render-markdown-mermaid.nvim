local M = {}

local function check_meruni()
    local native = require('render_markdown_mermaid.native')
    local ok, err = pcall(native.check)
    if ok then
        vim.health.ok('Meruni ' .. native.version .. ' LuaJIT smoke test passed')
    else
        vim.health.error(tostring(err))
    end
end

function M.check()
    vim.health.start('render-markdown-mermaid.nvim')
    if vim.fn.has('nvim-0.11.5') == 1 then
        vim.health.ok('Neovim >= 0.11.5')
    else
        vim.health.error('Neovim >= 0.11.5 is required')
        return
    end
    local plugin = require('render_markdown_mermaid')
    check_meruni()
    local ok, api = pcall(require, 'render-markdown')
    if ok and type(api.render) == 'function' and type(api.get) == 'function' then
        vim.health.ok('render-markdown public render/get API found')
    else
        vim.health.error('render-markdown.nvim >= 8.14.0 is required')
    end
    if not plugin.is_setup() then
        vim.health.info(
            'setup() has not been called yet; ensure render-markdown custom_handlers.markdown calls require("render_markdown_mermaid").parse'
        )
    end
    local parser = pcall(vim.treesitter.query.parse, 'markdown', '(fenced_code_block) @fence')
    if parser then
        vim.health.ok('Markdown Tree-sitter parser found')
    else
        vim.health.error(
            'Markdown Tree-sitter parser is missing',
            { 'Install the markdown parser with your parser manager' }
        )
    end
end

return M
