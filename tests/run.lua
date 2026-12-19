vim.opt.runtimepath:prepend(vim.fn.getcwd())
local separator = vim.fn.has('win32') == 1 and ';' or ':'
for _, path in ipairs(vim.split(vim.env.NVIM_TEST_RTP or '', separator, { plain = true, trimempty = true })) do
    vim.opt.runtimepath:append(path)
end
vim.cmd('runtime plugin/render_markdown_mermaid.lua')

local fences_mod = require('render_markdown_mermaid.fences')
local native = require('render_markdown_mermaid.native')
local plugin = require('render_markdown_mermaid')
local failures, passed = {}, 0
local original_system = vim.system
local original_api = package.loaded['render-markdown']
local original_columns = vim.o.columns
local original_ambiwidth = vim.o.ambiwidth
local buffers, restore_parse = {}, nil
local request = 'flowchart LR; A[客户端] -->|请求| B[服务端]'

local function equal(expected, actual)
    assert(vim.deep_equal(expected, actual), 'expected ' .. vim.inspect(expected) .. ', got ' .. vim.inspect(actual))
end

local function buffer(lines)
    local buf = vim.api.nvim_create_buf(true, false)
    buffers[#buffers + 1] = buf
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines or {})
    return buf
end

local function context(buf)
    local parser = vim.treesitter.get_parser(buf, 'markdown')
    return { buf = buf, root = parser:parse()[1]:root(), last = true }
end

local function wait(predicate)
    assert(vim.wait(4000, predicate, 10), 'Timed out waiting for result')
end

local function fenced(...)
    local lines = {}
    for _, source in ipairs({ ... }) do
        lines[#lines + 1] = '```mermaid'
        vim.list_extend(lines, vim.split(source, '\n'))
        vim.list_extend(lines, { '```', '' })
    end
    return lines
end

local function settled(buf)
    wait(function()
        local diagrams = plugin.info(buf).diagrams
        for _, diagram in ipairs(diagrams) do
            if diagram.status == 'queued' then
                return false
            end
        end
        return #diagrams > 0
    end)
    return plugin.info(buf).diagrams
end

-- Keep a reference to each real handle to distinguish explicit close() from GC.
local function observe_parses()
    local module = native.load()
    local parse, calls = module.parse, {}
    module.parse = function(source)
        local diagram = parse(source)
        calls[#calls + 1] = { source = source, diagram = diagram }
        return diagram
    end
    restore_parse = function()
        module.parse = parse
    end
    return calls
end

local function reset_windows()
    vim.cmd('silent! tabonly!')
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
        if vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_config(win).relative ~= '' then
            pcall(vim.api.nvim_win_close, win, true)
        end
    end
    vim.cmd('silent! only!')
end

local function test(name, run)
    reset_windows()
    vim.o.columns = original_columns
    vim.o.ambiwidth = original_ambiwidth
    plugin.setup()
    package.loaded['render-markdown'] = {
        get = function()
            return false
        end,
        render = function() end,
    }
    local ok, err = xpcall(run, debug.traceback)
    if restore_parse then
        restore_parse()
        restore_parse = nil
    end
    reset_windows()
    for _, buf in ipairs(buffers) do
        if vim.api.nvim_buf_is_valid(buf) then
            vim.api.nvim_buf_delete(buf, { force = true })
        end
    end
    buffers = {}
    vim.o.columns = original_columns
    vim.o.ambiwidth = original_ambiwidth
    vim.system = original_system
    package.loaded['render-markdown'] = original_api
    if ok then
        passed = passed + 1
        print('PASS ' .. name)
    else
        failures[#failures + 1] = name .. '\n' .. err
        print('FAIL ' .. name)
    end
end

test('only unindented top-level closed Mermaid fences (case-insensitive) are extracted', function()
    local buf = buffer({
        '# Heading',
        '',
        '```mermaid',
        'graph LR',
        ' A-->B',
        '```',
        '',
        '```Mermaid',
        'graph TD',
        ' C-->D',
        '```',
        '',
        '  ```mermaid',
        '  graph LR',
        '  X-->Y',
        '  ```',
        '',
        '> ```mermaid',
        '> graph LR',
        '> A-->B',
        '> ```',
        '',
        '- item',
        '',
        '  ```mermaid',
        '  graph LR',
        '  A-->B',
        '  ```',
        '',
        '````markdown',
        '```mermaid',
        'graph LR',
        ' N-->M',
        '```',
        '````',
        '',
        '```lua',
        'print(1)',
        '```',
        '',
        '```mermaid',
        'graph LR',
        ' A-->C',
    })
    local extracted = fences_mod.collect(context(buf))
    equal(2, #extracted)
    equal(2, extracted[1].row)
    equal('graph LR\n A-->B', extracted[1].source)
    equal(7, extracted[2].row)
    equal('graph TD\n C-->D', extracted[2].source)
end)

test('Meruni never downloads on parse or installs a corrupt response', function()
    local stdpath = vim.fn.stdpath
    local data = vim.fn.tempname()
    local download
    local modules = {
        'render_markdown_mermaid',
        'render_markdown_mermaid.renderer',
        'render_markdown_mermaid.meruni',
        'render_markdown_mermaid.native',
    }
    local saved = {}
    for _, mod in ipairs(modules) do
        saved[mod] = package.loaded[mod]
        package.loaded[mod] = nil
    end
    vim.fn.stdpath = function(kind)
        return kind == 'data' and data or stdpath(kind)
    end
    vim.system = function(command, ...)
        if command[1] ~= 'curl' and command[1] ~= 'curl.exe' then
            return original_system(command, ...)
        end
        for i, arg in ipairs(command) do
            if arg == '--output' then
                download = command[i + 1]
                assert(vim.startswith(vim.fs.normalize(download), vim.fs.normalize(data) .. '/'))
                assert(vim.fn.writefile({ 'not a LuaJIT module' }, download) == 0)
            end
        end
        return {
            wait = function()
                return { code = 0 }
            end,
        }
    end
    local ok, err = xpcall(function()
        local fresh = require('render_markdown_mermaid')
        fresh.setup()
        local buf = buffer({ '```mermaid', 'graph LR', ' A-->B', '```' })
        equal({}, fresh.parse(context(buf)))
        wait(function()
            return fresh.info(buf).diagrams[1].status == 'error'
        end)
        assert(fresh.info(buf).diagrams[1].message:find(':MeruniInstall'))
        equal(nil, download)
        local installed, message = pcall(fresh.install)
        assert(not installed and message:find('SHA-256 mismatch', 1, true), tostring(message))
        equal({}, vim.fn.readdir(vim.fs.dirname(download)))
    end, debug.traceback)
    vim.api.nvim_exec_autocmds('VimLeavePre', { group = 'RenderMarkdownMermaid' })
    for _, mod in ipairs(modules) do
        package.loaded[mod] = saved[mod]
    end
    vim.fn.stdpath = stdpath
    vim.fn.delete(data, 'rf')
    assert(ok, err)
end)

test('unchanged and duplicate fences reuse one diagram across buffers and widths', function()
    local calls = observe_parses()
    local buf = buffer(fenced(request, request))
    vim.api.nvim_set_current_buf(buf)
    local source = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    local ctx = context(buf)
    ctx.last = nil
    equal({}, plugin.parse(ctx))
    equal('ready', settled(buf)[1].status)
    local marks = plugin.parse(ctx)
    equal(2, #marks)
    equal(0, marks[1].start_row)
    equal(4, marks[2].start_row)
    equal(source, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
    vim.api.nvim_buf_set_lines(buf, 0, 0, false, { 'Prose', '' })
    equal(2, plugin.parse(context(buf))[1].start_row)
    equal(1, #plugin.parse(context(buffer(fenced(request)))))

    local float = vim.api.nvim_open_win(buf, false, { relative = 'editor', row = 1, col = 1, width = 8, height = 4 })
    equal(2, #plugin.parse(context(buf)))
    vim.api.nvim_win_close(float, true)
    vim.cmd('vsplit')
    for _, width in ipairs({ 26, 25, 27 }) do
        vim.api.nvim_win_set_width(0, width)
        plugin.parse(context(buf))
        local info = settled(buf)
        equal(width == 25 and 'too_wide' or 'ready', info[1].status)
        equal(width, info[1].available_width)
        local current = plugin.parse(context(buf))
        if width == 25 then
            equal({}, current)
            assert(plugin.format_info(plugin.info(buf)):find('too_wide'))
        else
            equal(2, #current)
            equal(width, info[1].width)
        end
    end
    vim.cmd('close')
    equal(1, #calls)
end)

test('LRU eviction and setup close diagrams without invalidating displayed frames', function()
    plugin.setup({ cache_size = 2 })
    local calls = observe_parses()
    local function render(source)
        local buf = buffer(fenced(source))
        plugin.parse(context(buf))
        equal('ready', settled(buf)[1].status)
        return buf
    end
    render(request)
    local second = render('graph LR; C-->D')
    render(request)
    render('graph LR; E-->F')
    equal(3, #calls)
    equal('invalid_argument', calls[2].diagram:render().error.code)
    equal(1, #plugin.parse(context(second)))
    assert(not calls[1].diagram:render().error)
    plugin.setup()
    equal('invalid_argument', calls[1].diagram:render().error.code)
    equal('invalid_argument', calls[3].diagram:render().error.code)
end)

test('superseded, detached and disposed requests never reach Meruni', function()
    local calls = observe_parses()
    local buf = buffer(fenced('graph LR; A-->B'))
    plugin.parse(context(buf))
    plugin.setup()
    plugin.parse(context(buf))
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'Removed' })
    equal({}, plugin.parse(context(buf)))
    local detached = buffer(fenced('graph LR; A-->C'))
    plugin.parse(context(detached))
    vim.api.nvim_buf_delete(detached, { force = true })
    local keep = buffer(fenced(request))
    plugin.parse(context(keep))
    equal('ready', settled(keep)[1].status)
    equal({}, plugin.info(buf).diagrams)
    equal({}, plugin.info(detached).diagrams)
    equal(1, #calls)
    equal(request, calls[1].source)
end)

test('visible fences go first even when the same source occurs off-screen', function()
    local calls = observe_parses()
    local lines = fenced('graph LR; A-->B', request)
    for i = 1, 100 do
        lines[#lines + 1] = 'line ' .. i
    end
    lines[#lines + 1] = ''
    vim.list_extend(lines, fenced(request))
    local buf = buffer(lines)
    vim.api.nvim_set_current_buf(buf)
    vim.api.nvim_win_set_cursor(0, { #lines - 2, 0 })
    vim.cmd('normal! zz')
    plugin.parse(context(buf))
    equal(3, #settled(buf))
    equal(2, #calls)
    equal(request, calls[1].source)
end)

test('invalid input and resource limits fall back without suppressing later diagrams', function()
    local calls = observe_parses()
    local buf = buffer(fenced('flowchart LR\nA -->', 'graph LR; A[' .. string.rep('x', 4096) .. ']', request))
    plugin.parse(context(buf))
    local info = settled(buf)
    equal('error', info[1].status)
    assert(info[1].message:find('invalid_syntax') and info[1].message:find('endpoint'))
    equal('error', info[2].status)
    assert(info[2].message:find('input_bytes') and info[2].message:find('4096'))
    equal('ready', info[3].status)
    equal(1, #plugin.parse(context(buf)))
    equal(3, #calls)
end)

test('the MCP fixture preserves subgraphs, labels and bidirectional edges', function()
    local columns = vim.o.columns
    vim.o.columns = 120
    local source = table.concat(vim.fn.readfile('tests/fixtures/mcp.mmd'), '\n')
    local buf = buffer(fenced(source))
    plugin.parse(context(buf))
    equal('ready', settled(buf)[1].status)
    local mark = plugin.parse(context(buf))[1]
    vim.o.columns = columns
    local lines = {}
    for i, row in ipairs(mark.opts.virt_lines) do
        local chunks = {}
        for j, chunk in ipairs(row) do
            chunks[j] = chunk[1]
        end
        lines[i] = table.concat(chunks)
    end
    local text = table.concat(lines, '\n')
    for _, label in ipairs({
        'Server 1',
        'Server 2',
        'Server 3',
        'Resource A',
        'Resource B',
        'Resource C',
        'Host',
        'Local machine',
        'Internet',
        '◄',
        '▶',
    }) do
        assert(text:find(label, 1, true), label)
    end
end)

test('refresh retries stop when the public handler acknowledges completion', function()
    local buf = buffer(fenced(request))
    vim.api.nvim_set_current_buf(buf)
    local renders, defers_after_ack = 0, 0
    local original_defer = vim.defer_fn
    vim.defer_fn = function(...)
        if renders >= 3 then
            defers_after_ack = defers_after_ack + 1
        end
        return original_defer(...)
    end
    package.loaded['render-markdown'] = {
        get = function(target)
            return target == buf
        end,
        render = function(args)
            equal(buf, args.buf)
            renders = renders + 1
            if renders == 3 then
                equal(1, #plugin.parse(context(buf)))
            end
        end,
    }
    local ok, err = xpcall(function()
        plugin.parse(context(buf))
        wait(function()
            return renders == 3
        end)
        vim.wait(300, function()
            return renders > 3
        end, 10)
        equal(3, renders)
        equal(0, defers_after_ack)
    end, debug.traceback)
    vim.defer_fn = original_defer
    assert(ok, err)
end)

test('unacknowledged requests stop retrying and recover on window entry', function()
    local buf = buffer(fenced(request))
    vim.api.nvim_set_current_buf(buf)
    local renders, visible, marks = 0, false, nil
    package.loaded['render-markdown'] = {
        get = function()
            return true
        end,
        render = function()
            renders = renders + 1
            if visible then
                marks = plugin.parse(context(buf))
            end
        end,
    }

    -- Drain the retry sequence without sleeping through its backoff.
    local defer, pending = vim.defer_fn, {}
    vim.defer_fn = function(callback)
        pending[#pending + 1] = callback
    end
    local ok, err = xpcall(function()
        plugin.parse(context(buf))
        equal('ready', settled(buf)[1].status)
        while #pending > 0 and renders < 20 do
            table.remove(pending, 1)()
        end
        assert(renders > 1 and #pending == 0, 'refresh retries did not stop')
        equal(nil, plugin.info(buf).refresh_error)
    end, debug.traceback)
    vim.defer_fn = defer
    assert(ok, err)
    visible = true
    vim.schedule(function()
        vim.api.nvim_exec_autocmds('WinEnter', { buffer = buf })
    end)
    wait(function()
        return marks and #marks == 1
    end)
end)

test('disabled previews stay disabled; explicit retry preserves custom highlights', function()
    local buf = buffer(fenced(request))
    vim.api.nvim_set_current_buf(buf)
    local enabled, checked, marks = false, false, nil
    package.loaded['render-markdown'] = {
        get = function(target)
            checked = target == buf
            return enabled
        end,
        render = function()
            marks = plugin.parse(context(buf))
        end,
    }
    plugin.setup({ highlights = { edgeLabel = 'Special' }, allow_warnings = true })
    plugin.parse(context(buf))
    wait(function()
        return checked
    end)
    equal(nil, marks)
    enabled = true
    vim.cmd('MermaidPreviewRetry')
    wait(function()
        return marks and #marks == 1
    end)
    assert(vim.inspect(marks[1].opts.virt_lines):find('Special'))
    equal(true, plugin.config().allow_warnings)
end)

test('non-Markdown host injections, nested Markdown trees and multi-root passes work together', function()
    local md = buffer({
        '````markdown',
        '```mermaid',
        'graph LR',
        ' A-->B',
        '```',
        '````',
    })
    local md_parser = vim.treesitter.get_parser(md, 'markdown')
    md_parser:parse(true)
    local md_trees = 0
    md_parser:for_each_tree(function(tree, ltree)
        if ltree:lang() == 'markdown' then
            md_trees = md_trees + 1
            equal({}, fences_mod.collect({ buf = md, root = tree:root() }))
        end
    end)
    assert(md_trees >= 2, 'expected nested markdown tree')

    local original_injections = vim.treesitter.query.get_files('lua', 'injections')
    local prior_query = {}
    for _, file in ipairs(original_injections) do
        vim.list_extend(prior_query, vim.fn.readfile(file))
    end
    vim.treesitter.query.set(
        'lua',
        'injections',
        '((string_content) @injection.content (#set! injection.language "markdown"))'
    )
    local ok, err = xpcall(function()
        local host = buffer({
            'local first = [[',
            '```mermaid',
            'graph LR',
            ' A-->B',
            '```',
            '',
            '````markdown',
            '```mermaid',
            'graph LR',
            ' N-->M',
            '```',
            '````',
            ']]',
            'local second = [[',
            '```mermaid',
            'graph TD',
            ' C-->D',
            '```',
            ']]',
        })
        vim.bo[host].filetype = 'lua'
        local parser = vim.treesitter.get_parser(host, 'lua')
        parser:parse(true)
        local roots = {}
        parser:for_each_tree(function(tree, ltree)
            if ltree:lang() == 'markdown' then
                roots[#roots + 1] = tree:root()
            end
        end)
        assert(#roots >= 3, 'expected two top-level injections and one nested tree')
        local calls = observe_parses()
        for i, root in ipairs(roots) do
            equal({}, plugin.parse({ buf = host, root = root, last = i == #roots }))
            if i < #roots then
                equal(0, #calls)
            end
        end
        local info = settled(host)
        equal(2, #info)
        equal(2, info[1].row)
        equal('ready', info[1].status)
        equal(15, info[2].row)
        equal('ready', info[2].status)
        local total_marks = 0
        for i, root in ipairs(roots) do
            total_marks = total_marks + #plugin.parse({ buf = host, root = root, last = i == #roots })
        end
        equal(2, total_marks)
        equal(2, #calls)
    end, debug.traceback)
    vim.treesitter.query.set('lua', 'injections', table.concat(prior_query, '\n'))
    assert(ok, err)
end)

test('ambiwidth double falls back to source when Neovim display width exceeds window width', function()
    vim.o.columns = 30
    local buf = buffer(fenced(request))
    vim.api.nvim_set_current_buf(buf)
    plugin.parse(context(buf))
    local single = settled(buf)[1]
    equal('ready', single.status)
    equal(27, single.width)
    equal(1, #plugin.parse(context(buf)))

    vim.o.ambiwidth = 'double'
    local double = plugin.info(buf).diagrams[1]
    equal('too_wide', double.status)
    equal(30, double.available_width)
    assert(double.width > 30, tostring(double.width))
    equal({}, plugin.parse(context(buf)))
end)

test('cross-tab refreshes defer until return and TabEnter updates unfocused splits and float-only buffers', function()
    vim.o.columns = 120
    local buf = buffer(fenced(request))
    local other = buffer({ '# Other' })
    vim.api.nvim_set_current_buf(buf)
    vim.cmd('vsplit')
    vim.api.nvim_win_set_width(0, 25)
    local narrow_win = vim.api.nvim_get_current_win()
    vim.cmd('wincmd w')
    vim.api.nvim_set_current_buf(other)
    -- Tab 1 now has `other` focused and `buf` visible in an unfocused 25-column split.
    local events = {}
    package.loaded['render-markdown'] = {
        get = function(target)
            return target == buf
        end,
        render = function(args)
            local width = fences_mod.width(args.buf)
            local marks = plugin.parse(context(args.buf))
            events[#events + 1] = { tab = vim.api.nvim_get_current_tabpage(), width = width, marks = #marks }
        end,
    }
    plugin.parse(context(buf))
    -- Switch to Tab 2 (showing `buf` nowhere) before the async render finishes.
    vim.cmd('tabnew')
    equal('too_wide', settled(buf)[1].status)
    vim.wait(150, function()
        return #events > 0
    end, 10)
    equal({}, events)

    -- Return to Tab 1 where `buf` is unfocused: TabEnter must recover at 25 cols, not 120.
    vim.cmd('tabprevious')
    wait(function()
        return #events >= 1
    end)
    equal(25, events[1].width)
    equal(0, events[1].marks)

    -- Open `buf` in a wide Tab 2 (120 cols) so it renders ready, then switch back to Tab 1
    -- where `buf` sits in the unfocused 25-column split.
    vim.cmd('tabnext')
    vim.api.nvim_set_current_buf(buf)
    plugin.parse(context(buf))
    equal('ready', settled(buf)[1].status)
    equal(1, #plugin.parse(context(buf)))
    events = {}
    vim.cmd('tabprevious')
    wait(function()
        return #events >= 1
    end)
    equal(25, events[#events].width)
    equal(0, events[#events].marks)
    assert(vim.api.nvim_win_is_valid(narrow_win))

    -- Float-only buffer uses the floating window's width instead of vim.o.columns.
    local float_buf = buffer(fenced(request))
    local float_win = vim.api.nvim_open_win(float_buf, false, {
        relative = 'editor',
        row = 1,
        col = 1,
        width = 25,
        height = 6,
    })
    equal(25, fences_mod.width(float_buf))
    equal(true, fences_mod.in_current_tab(float_buf))
    vim.api.nvim_win_close(float_win, true)
end)

test('unacknowledged refreshes recover on ModeChanged after returning from a non-rendering mode', function()
    local buf = buffer(fenced(request))
    vim.api.nvim_set_current_buf(buf)
    local rendering, marks = false, nil
    package.loaded['render-markdown'] = {
        get = function()
            return true
        end,
        render = function()
            if rendering then
                marks = plugin.parse(context(buf))
            end
        end,
    }
    local defer, pending = vim.defer_fn, {}
    vim.defer_fn = function(callback)
        pending[#pending + 1] = callback
    end
    local ok, err = xpcall(function()
        plugin.parse(context(buf))
        equal('ready', settled(buf)[1].status)
        while #pending > 0 do
            table.remove(pending, 1)()
        end
    end, debug.traceback)
    vim.defer_fn = defer
    assert(ok, err)
    equal(nil, marks)
    rendering = true
    vim.schedule(function()
        vim.api.nvim_exec_autocmds('ModeChanged', { buffer = buf })
    end)
    wait(function()
        return marks and #marks == 1
    end)
end)

test('healthcheck validates Meruni loading and rendering without errors', function()
    local errors, oks = {}, {}
    local original_health = vim.health
    vim.health = {
        start = function() end,
        ok = function(msg)
            oks[#oks + 1] = msg
        end,
        info = function() end,
        warn = function() end,
        error = function(msg)
            errors[#errors + 1] = msg
        end,
    }
    package.loaded['render-markdown'] = {
        get = function()
            return true
        end,
        render = function() end,
    }
    local ok, err = pcall(require('render_markdown_mermaid.health').check)
    vim.health = original_health
    assert(ok, err)
    equal({}, errors)
    assert(table.concat(oks, ' '):find('LuaJIT smoke test passed'), vim.inspect(oks))
end)

if #failures > 0 then
    io.stderr:write(table.concat(failures, '\n\n') .. '\n')
    vim.cmd('cquit 1')
else
    print(('%d Lua tests passed'):format(passed))
    vim.cmd('qa!')
end
