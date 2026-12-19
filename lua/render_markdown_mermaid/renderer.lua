local fences = require('render_markdown_mermaid.fences')
local meruni = require('render_markdown_mermaid.meruni')

local Renderer = {}
Renderer.__index = Renderer
local lifecycle = vim.api.nvim_create_augroup('RenderMarkdownMermaid', { clear = false })
local queued = { status = 'queued' }
local slice_ns = 4 * 1000 * 1000

local function width_changed(buf, state)
    return state.columns ~= nil and next(state.items) ~= nil and fences.width(buf) ~= state.columns
end

function Renderer.new(options)
    local self = setmetatable({
        options = options,
        buffers = {},
        cache = {},
        clock = 0,
        disposed = false,
    }, Renderer)
    self.leave = vim.api.nvim_create_autocmd('VimLeavePre', {
        group = lifecycle,
        callback = function()
            self:dispose()
        end,
    })
    self.tab_enter = vim.api.nvim_create_autocmd('TabEnter', {
        group = lifecycle,
        callback = function()
            if self.disposed then
                return
            end
            for buf, state in pairs(self.buffers) do
                if
                    vim.api.nvim_buf_is_valid(buf)
                    and fences.in_current_tab(buf)
                    and (state.needs_refresh or width_changed(buf, state))
                then
                    self:refresh(buf, state)
                end
            end
        end,
    })
    return self
end

-- Only the shared LRU owns diagrams. Live buffers keep Lua results, so
-- eviction can close a diagram without invalidating another buffer's marks.
function Renderer:cached(source, columns)
    local entry = self.cache[source]
    if entry then
        self.clock = self.clock + 1
        entry.used = self.clock
        -- Parse and load failures are independent of the viewport.
        if not entry.diagram or entry.columns == columns then
            return entry.result
        end
    end
end

function Renderer:render(source, columns)
    -- Another buffer can reuse or evict a diagram between parse and this turn.
    local hit = self:cached(source, columns)
    if hit then
        return hit
    end
    local entry = self.cache[source]
    local ok, result, diagram = pcall(meruni.render, source, columns, entry and entry.diagram, self.options)
    if not ok then
        result = { status = 'error', message = tostring(result) }
        diagram = entry and entry.diagram
    end
    if not entry then
        if vim.tbl_count(self.cache) >= self.options.cache_size then
            local oldest, age = nil, math.huge
            for key, item in pairs(self.cache) do
                if item.used < age then
                    oldest, age = key, item.used
                end
            end
            if self.cache[oldest].diagram then
                self.cache[oldest].diagram:close()
            end
            self.cache[oldest] = nil
        end
        self.clock = self.clock + 1
        entry = { used = self.clock }
        self.cache[source] = entry
    end
    entry.diagram, entry.columns, entry.result = diagram, columns, result
    return result
end

function Renderer:forget(buf)
    local state = self.buffers[buf]
    self.buffers[buf] = nil
    if state then
        pcall(vim.api.nvim_del_autocmd, state.cleanup)
        pcall(vim.api.nvim_del_autocmd, state.resume)
    end
end

function Renderer:dispose()
    if self.disposed then
        return
    end
    self.disposed = true
    pcall(vim.api.nvim_del_autocmd, self.leave)
    pcall(vim.api.nvim_del_autocmd, self.tab_enter)
    for _, buf in ipairs(vim.tbl_keys(self.buffers)) do
        self:forget(buf)
    end
    for _, entry in pairs(self.cache) do
        if entry.diagram then
            entry.diagram:close()
        end
    end
    self.cache = {}
end

-- A render request may be dropped inside render-markdown's debounce window.
-- Retry through the public API until parse acknowledges it, without reading its state.
function Renderer:refresh(buf, state)
    state.needs_refresh = true
    if state.refresh then
        return
    end
    local token = {}
    state.refresh = token
    local delays = { 0, 50, 100, 200, 400, 800, 1600 }
    local function attempt(index)
        vim.defer_fn(function()
            if self.disposed or self.buffers[buf] ~= state or state.refresh ~= token then
                return
            end
            if not vim.api.nvim_buf_is_valid(buf) or not vim.api.nvim_buf_is_loaded(buf) then
                state.refresh = nil
                return
            end
            local ok, api = pcall(require, 'render-markdown')
            if not ok or type(api.render) ~= 'function' or type(api.get) ~= 'function' then
                state.refresh_error = 'render-markdown public render/get API is unavailable'
                state.refresh = nil
                return
            end
            if not api.get(buf) or not fences.in_current_tab(buf) then
                state.refresh = nil
                return
            end
            local rendered, err = pcall(api.render, { buf = buf })
            if not rendered then
                state.refresh_error = tostring(err)
                state.refresh = nil
                return
            end
            if state.refresh ~= token then
                return
            end
            if index < #delays then
                attempt(index + 1)
            else
                -- Disabled buffers and non-rendering modes legitimately do not parse.
                -- Keep needs_refresh set so returning to a rendering mode/window retries.
                vim.schedule(function()
                    if state.refresh == token then
                        state.refresh = nil
                    end
                end)
            end
        end, delays[index])
    end
    attempt(1)
end

function Renderer:state(buf)
    local state = self.buffers[buf]
    if not state then
        state = { items = {}, report = {}, needs_refresh = false, columns = nil }
        self.buffers[buf] = state
        -- Own cleanup handles so repeated setup/retry does not retain old
        -- renderer instances through permanent buffer-attachment callbacks.
        state.cleanup = vim.api.nvim_create_autocmd({ 'BufUnload', 'BufWipeout' }, {
            group = lifecycle,
            buffer = buf,
            callback = function()
                self:forget(buf)
            end,
        })
        state.resume = vim.api.nvim_create_autocmd({ 'BufWinEnter', 'WinEnter', 'ModeChanged' }, {
            group = lifecycle,
            buffer = buf,
            callback = function(args)
                if self.disposed or self.buffers[buf] ~= state then
                    return
                end
                if state.needs_refresh then
                    self:refresh(buf, state)
                elseif (args.event == 'BufWinEnter' or args.event == 'WinEnter') and width_changed(buf, state) then
                    self:refresh(buf, state)
                end
            end,
        })
    end
    return state
end

local function pending_sources(buf, state)
    local sources, seen = {}, {}
    local ranges
    local function enqueue(source)
        if not seen[source] then
            seen[source] = true
            sources[#sources + 1] = source
        end
    end
    for _, fence in ipairs(state.report) do
        if state.items[fence.source] == queued then
            ranges = ranges or fences.visible_ranges(buf)
            for _, range in ipairs(ranges) do
                if fence.row >= range[1] and fence.row <= range[2] then
                    enqueue(fence.source)
                    break
                end
            end
        end
    end
    if ranges then
        for _, fence in ipairs(state.report) do
            if state.items[fence.source] == queued then
                enqueue(fence.source)
            end
        end
    end
    return sources
end

-- Meruni calls are synchronous. Defer them out of the Tree-sitter callback
-- and yield between diagrams after a short slice of the editor's main loop.
function Renderer:schedule(buf, state)
    local sources = pending_sources(buf, state)
    if #sources == 0 then
        return
    end
    local items, columns = state.items, state.columns
    local index = 1
    local function step()
        if self.buffers[buf] ~= state or state.items ~= items then
            return
        end
        local deadline = vim.uv.hrtime() + slice_ns
        repeat
            local source = sources[index]
            items[source] = self:render(source, columns)
            index = index + 1
        until index > #sources or vim.uv.hrtime() >= deadline
        if index <= #sources then
            vim.defer_fn(step, 1)
        end
        self:refresh(buf, state)
    end
    vim.schedule(step)
end

function Renderer:parse(ctx)
    local buf = ctx.buf
    local state = self:state(buf)
    state.refresh, state.refresh_error, state.needs_refresh = nil, nil, false
    if not state.collecting then
        local columns = fences.width(buf)
        if state.columns ~= columns then
            state.items = {}
        end
        state.columns = columns
        state.collecting, state.report = {}, {}
    end
    local marks = {}
    for _, fence in ipairs(fences.collect(ctx)) do
        state.report[#state.report + 1] = fence
        local source = fence.source
        local result = state.collecting[source] or self:cached(source, state.columns) or state.items[source] or queued
        state.collecting[source] = result
        if result.status == 'ready' and meruni.width(result) <= state.columns then
            marks[#marks + 1] = {
                conceal = false,
                start_row = fence.row,
                start_col = 0,
                opts = { virt_lines = result.virt_lines, virt_lines_above = true },
            }
        end
    end
    -- A single render request can contain multiple Markdown trees. Replacing
    -- the table at the last root also invalidates work from the previous pass.
    if ctx.last ~= false then
        state.items, state.collecting = state.collecting, nil
        self:schedule(buf, state)
    end
    return marks
end

function Renderer:info(buf)
    local state = self.buffers[buf]
    if not state then
        return { diagrams = {}, message = 'No Mermaid fences parsed in this buffer' }
    end
    local available = fences.width(buf)
    local diagrams = {}
    for _, fence in ipairs(state.report) do
        local result = (state.collecting or state.items)[fence.source] or queued
        local status = result.status
        local message = result.message
        local diagram_width
        if status == 'ready' then
            diagram_width = meruni.width(result)
            if diagram_width > available then
                status = 'too_wide'
                message = ('Diagram width %d exceeds available window width %d'):format(diagram_width, available)
            end
        end
        diagrams[#diagrams + 1] = {
            row = fence.row + 1,
            status = status,
            message = message,
            width = diagram_width,
            available_width = (diagram_width or status == 'too_wide') and available or nil,
            warnings = result.warnings,
        }
    end
    return { diagrams = diagrams, refresh_error = state.refresh_error }
end

return Renderer
