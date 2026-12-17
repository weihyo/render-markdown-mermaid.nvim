---@class RenderMarkdownMermaidHighlights
---@field border? string Highlight group for box borders and subgraph frames
---@field text? string Highlight group for node and participant labels
---@field edge? string Highlight group for connectors and arrowheads
---@field edgeLabel? string Highlight group for edge labels
---@field title? string Highlight group for diagram titles
---@field none? string Highlight group for blank/filler cells

---@class RenderMarkdownMermaidOptions
---@field cache_size? integer Maximum cached conversion entries (default: `128`)
---@field allow_warnings? boolean Render diagrams with warnings (default: `false`)
---@field highlights? RenderMarkdownMermaidHighlights Highlight groups per semantic role

---@class RenderMarkdownMermaidDiagramInfo
---@field row integer 1-based line number of the opening fence
---@field status 'queued'|'ready'|'too_wide'|'error'
---@field message? string
---@field width? integer Rendered diagram display width in columns
---@field available_width? integer Available display width in the narrowest relevant window
---@field warnings? string[]

---@class RenderMarkdownMermaidBufferInfo
---@field diagrams RenderMarkdownMermaidDiagramInfo[]
---@field message? string
---@field refresh_error? string

local M = {}
local engine
local Renderer = require('render_markdown_mermaid.renderer')
local highlight_group = vim.api.nvim_create_augroup('RenderMarkdownMermaidHighlights', { clear = true })

local default_highlights = {
    border = 'RenderMarkdownMermaidBorder',
    text = 'RenderMarkdownMermaidText',
    edge = 'RenderMarkdownMermaidEdge',
    edgeLabel = 'RenderMarkdownMermaidEdgeLabel',
    title = 'RenderMarkdownMermaidTitle',
    none = 'RenderMarkdownMermaidNone',
}

local highlight_links = {
    RenderMarkdownMermaidBorder = 'Comment',
    RenderMarkdownMermaidText = 'Normal',
    RenderMarkdownMermaidEdge = 'Operator',
    RenderMarkdownMermaidEdgeLabel = 'Special',
    RenderMarkdownMermaidTitle = 'Title',
    RenderMarkdownMermaidNone = 'Normal',
}

local defaults = {
    cache_size = 128,
    allow_warnings = false,
    highlights = default_highlights,
}

local options

local function define_default_highlights()
    for group, target in pairs(highlight_links) do
        vim.api.nvim_set_hl(0, group, { default = true, link = target })
    end
end

---@param info RenderMarkdownMermaidBufferInfo
---@return string
function M.format_info(info)
    if info.message and #info.diagrams == 0 then
        return info.message
    end
    local lines = {}
    if #info.diagrams == 0 then
        lines[#lines + 1] = 'No Mermaid fences parsed in this buffer'
    else
        for _, diagram in ipairs(info.diagrams) do
            local line = ('Line %d: %s'):format(diagram.row, diagram.status)
            if diagram.width then
                line = ('%s (%d/%d cols)'):format(line, diagram.width, diagram.available_width)
            end
            if diagram.message then
                line = line .. ' - ' .. diagram.message
            elseif diagram.warnings and #diagram.warnings > 0 then
                line = line .. ' (warnings: ' .. table.concat(diagram.warnings, '; ') .. ')'
            end
            lines[#lines + 1] = line
        end
    end
    if info.refresh_error then
        lines[#lines + 1] = 'Refresh error: ' .. info.refresh_error
    end
    return table.concat(lines, '\n')
end

---@param opts? RenderMarkdownMermaidOptions
function M.setup(opts)
    if vim.fn.has('nvim-0.11.5') ~= 1 then
        error('render-markdown-mermaid requires Neovim >= 0.11.5')
    end
    opts = opts or {}
    if type(opts) ~= 'table' then
        error('render-markdown-mermaid options must be a table')
    end
    for key in pairs(opts) do
        if defaults[key] == nil then
            error('Unknown render-markdown-mermaid option: ' .. tostring(key))
        end
    end
    local highlights = vim.deepcopy(default_highlights)
    if opts.highlights ~= nil then
        if type(opts.highlights) ~= 'table' then
            error('highlights must be a table')
        end
        for role, group in pairs(opts.highlights) do
            if default_highlights[role] == nil then
                error('Unknown render-markdown-mermaid highlight role: ' .. tostring(role))
            end
            if type(group) ~= 'string' or group == '' then
                error('highlights.' .. role .. ' must be a non-empty highlight group name')
            end
            highlights[role] = group
        end
    end
    local config = vim.tbl_extend('force', vim.deepcopy(defaults), opts)
    config.highlights = highlights
    if type(config.allow_warnings) ~= 'boolean' then
        error('allow_warnings must be a boolean')
    end
    if type(config.cache_size) ~= 'number' or config.cache_size < 1 or config.cache_size % 1 ~= 0 then
        error('cache_size must be a positive integer')
    end
    if engine then
        engine:dispose()
    end
    define_default_highlights()
    vim.api.nvim_clear_autocmds({ group = highlight_group })
    vim.api.nvim_create_autocmd('ColorScheme', {
        group = highlight_group,
        callback = define_default_highlights,
    })
    options = config
    engine = Renderer.new(config)
end

---@return boolean
function M.is_setup()
    return engine ~= nil
end

---Install the pinned LuaJIT module explicitly, never as a side effect of parsing.
---@return string path
function M.install()
    local native = require('render_markdown_mermaid.native')
    local path = native.install()
    native.check()
    if engine then
        M.retry()
    end
    return path
end

---@return table
function M.config()
    return vim.deepcopy(options or defaults)
end

---@param ctx { buf: integer, root: TSNode, last?: boolean }
---@return table[]
function M.parse(ctx)
    if not engine then
        M.setup()
    end
    return engine:parse(ctx)
end

---@param buf? integer
---@return RenderMarkdownMermaidBufferInfo
function M.info(buf)
    if not engine then
        return { diagrams = {}, message = 'No Mermaid fences parsed in this buffer' }
    end
    return engine:info(buf or vim.api.nvim_get_current_buf())
end

-- Global cache reset is explicit, so failed results never cause retry loops.
function M.retry()
    local buffers = engine and vim.tbl_keys(engine.buffers) or {}
    M.setup(options)
    for _, buf in ipairs(buffers) do
        if vim.api.nvim_buf_is_valid(buf) and vim.api.nvim_buf_is_loaded(buf) then
            engine:refresh(buf, engine:state(buf))
        end
    end
end

return M
