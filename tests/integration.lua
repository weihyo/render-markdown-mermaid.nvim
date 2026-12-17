vim.opt.runtimepath:prepend(vim.fn.getcwd())
local separator = vim.fn.has('win32') == 1 and ';' or ':'
for _, path in ipairs(vim.split(vim.env.NVIM_TEST_RTP or '', separator, { plain = true, trimempty = true })) do
    vim.opt.runtimepath:append(path)
end

local function run()
    local mermaid = require('render_markdown_mermaid')
    local markdown = require('render-markdown')
    mermaid.setup()
    -- Run the async path separately with a long debounce. Other interactions
    -- use zero to avoid testing upstream's native toggle throttling instead.
    local debounce = tonumber(vim.env.NVIM_TEST_DEBOUNCE or '0')
    markdown.setup({
        debounce = debounce,
        render_modes = true,
        anti_conceal = { enabled = false },
        custom_handlers = {
            markdown = {
                extends = true,
                parse = function(ctx)
                    local marks = mermaid.parse(ctx)
                    -- Represents another custom handler sharing the single slot.
                    marks[#marks + 1] = {
                        conceal = false,
                        start_row = 0,
                        start_col = 0,
                        opts = { virt_text = { { ' COMPOSED', 'Comment' } } },
                    }
                    return marks
                end,
            },
        },
    })
    vim.cmd('runtime plugin/render-markdown.lua')
    local buf = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_set_current_buf(buf)
    vim.bo[buf].filetype = 'markdown'
    local source = {
        '# Architecture',
        '',
        '```mermaid',
        'sequenceDiagram',
        ' participant A as 用户',
        ' participant B as 服务',
        ' A->>B: 请求',
        ' B-->>A: 返回',
        '```',
        '',
        '| Column | Value |',
        '| --- | --- |',
        '| A | B |',
        '',
        'End',
    }
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, source)
    local ns = vim.api.nvim_get_namespaces()['render-markdown.nvim']
    local function marks(target)
        return vim.api.nvim_buf_get_extmarks(target or buf, ns, 0, -1, { details = true })
    end
    local function preview(target, needle)
        for _, mark in ipairs(marks(target)) do
            if mark[4].virt_lines and vim.inspect(mark[4].virt_lines):find(needle or '用户') then
                return mark
            end
        end
    end
    local function wait(predicate, message)
        assert(vim.wait(6000, predicate, 10), message)
    end
    markdown.render({ buf = buf })
    wait(function()
        return preview() ~= nil
    end, 'Asynchronous preview was not applied through render-markdown')
    assert(preview()[2] == 2)
    local rendered_virt = vim.inspect(preview()[4].virt_lines)
    assert(rendered_virt:find('RenderMarkdownMermaidBorder'), 'Semantic border highlight missing')
    assert(rendered_virt:find('RenderMarkdownMermaidText'), 'Semantic text highlight missing')
    assert(vim.inspect(marks()):find('COMPOSED'), 'Composed custom handler was lost')
    assert(#marks() > 2, 'Builtin Markdown marks were lost')
    assert(vim.deep_equal(source, vim.api.nvim_buf_get_lines(buf, 0, -1, false)), 'Source changed')

    if debounce > 0 then
        print('PASS real render-markdown: async completion with debounce=' .. debounce)
        return
    end

    -- Turn off while no further edit is needed, then turn on from cached content.
    markdown.disable()
    wait(function()
        return #marks() == 0
    end, 'Marks survived global disable')
    markdown.enable()
    wait(function()
        return preview() ~= nil
    end, 'Preview did not return after enable')

    vim.api.nvim_buf_set_lines(buf, 0, 0, false, { 'New paragraph', '' })
    markdown.render({ buf = buf })
    wait(function()
        return preview() and preview()[2] == 4
    end, 'Preview did not move with source')

    -- Per-buffer disabling must not be undone by a late asynchronous refresh.
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { '```mermaid', 'graph LR', ' A[New]-->B[Diagram]', '```' })
    markdown.render({ buf = buf })
    markdown.buf_disable()
    wait(function()
        return #marks() == 0
    end, 'Marks survived buffer disable')
    wait(function()
        return mermaid.info(buf).diagrams[1] and mermaid.info(buf).diagrams[1].status == 'ready'
    end, 'Background diagram did not finish converting')
    vim.wait(400, function()
        return false
    end, 10)
    assert(#marks() == 0, 'Late completion reenabled a disabled buffer')
    markdown.buf_enable()
    wait(function()
        return preview(buf, 'Diagram') ~= nil
    end, 'New diagram did not return after buffer enable')

    -- Returning to a buffer that finished converting while hidden recovers the preview.
    local other = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { '```mermaid', 'graph LR', ' H[Hidden]-->R[Recovered]', '```' })
    markdown.render({ buf = buf })
    vim.api.nvim_set_current_buf(other)
    assert(preview(buf, 'Recovered') == nil, 'Preview should not exist before layout finishes')
    wait(function()
        return mermaid.info(buf).diagrams[1] and mermaid.info(buf).diagrams[1].status == 'ready'
    end, 'Hidden buffer diagram did not finish converting')
    vim.wait(100, function()
        return false
    end, 10)
    assert(preview(buf, 'Recovered') == nil, 'Hidden buffer should not render while not displayed')
    vim.api.nvim_set_current_buf(buf)
    wait(function()
        return preview(buf, 'Recovered') ~= nil
    end, 'Preview did not recover after returning to hidden buffer')
    vim.api.nvim_buf_delete(other, { force = true })

    -- Changing only the viewport must produce a fresh layout, not a clipped
    -- copy or a cached no_fit from the previous split.
    local request = { '# Narrow', '', '```mermaid', 'flowchart LR; A[客户端] -->|请求| B[服务端]', '```' }
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, request)
    vim.cmd('vsplit')
    local function resize(columns, expected)
        vim.api.nvim_win_set_width(0, columns)
        markdown.render({ buf = buf })
        wait(function()
            local info = mermaid.info(buf).diagrams[1]
            if not info or info.available_width ~= columns then
                return false
            end
            local mark = preview(buf, '客户端')
            if not expected then
                return info.status == 'too_wide' and not mark
            end
            if not mark or info.width ~= expected or info.status ~= 'ready' then
                return false
            end
            local label, width = false, 0
            for _, line in ipairs(mark[4].virt_lines) do
                local text = ''
                for _, chunk in ipairs(line) do
                    text = text .. chunk[1]
                    if chunk[1] == '请求' and chunk[2] == 'RenderMarkdownMermaidEdgeLabel' then
                        label = true
                    end
                end
                width = math.max(width, vim.fn.strdisplaywidth(text))
            end
            return label and width == expected
        end, 'Wrong Meruni layout or label at ' .. columns .. ' columns')
    end
    resize(27, 27)
    resize(26, 26)
    resize(25, nil)
    resize(26, 26)
    vim.cmd('close')
    assert(vim.deep_equal(request, vim.api.nvim_buf_get_lines(buf, 0, -1, false)))

    local warned = { '```mermaid', 'flowchart LR', 'A step1@-->|lookup| B', 'step1@{ step: 1 }', '```' }
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, warned)
    markdown.render({ buf = buf })
    wait(function()
        local info = mermaid.info(buf).diagrams[1]
        return info and info.status == 'error' and info.message:find('static edge labels')
    end, 'Meruni warning did not fall back to source')
    assert(not preview(buf, 'lookup'))
    mermaid.setup({ allow_warnings = true })
    markdown.render({ buf = buf })
    wait(function()
        local info = mermaid.info(buf).diagrams[1]
        return info and info.warnings and info.warnings[1]:find('static edge labels') and preview(buf, 'lookup')
    end, 'Meruni warning or allowed preview missing')

    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { '# No diagram', '', 'Only text' })
    markdown.render({ buf = buf })
    wait(function()
        for _, mark in ipairs(marks()) do
            if mark[4].virt_lines then
                return false
            end
        end
        return #mermaid.info(buf).diagrams == 0
    end, 'Preview survived fence deletion')
    vim.api.nvim_buf_delete(buf, { force = true })
    print('PASS real render-markdown: Meruni, resize, warnings, highlights, toggles, hidden recovery, deletion')
end

local ok, err = xpcall(run, debug.traceback)
if not ok then
    io.stderr:write(err .. '\n')
    vim.cmd('cquit 1')
end
vim.cmd('qa!')
