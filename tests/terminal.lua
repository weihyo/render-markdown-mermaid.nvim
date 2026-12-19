local function fail(err)
    io.stderr:write(tostring(err) .. '\n')
    vim.cmd('cquit 1')
end

local ok, err = xpcall(function()
    vim.opt.runtimepath:prepend(vim.fn.getcwd())
    for path in (vim.env.NVIM_TEST_RTP or ''):gmatch('[^:]+') do
        vim.opt.runtimepath:append(path)
    end
    vim.o.swapfile = false
    vim.o.shadafile = 'NONE'
    vim.o.laststatus = 0
    vim.o.showmode = false
    vim.o.termguicolors = true
    local mermaid = require('render_markdown_mermaid')
    local markdown = require('render-markdown')
    mermaid.setup()
    markdown.setup({
        debounce = 0,
        anti_conceal = { enabled = false },
        custom_handlers = { markdown = { extends = true, parse = mermaid.parse } },
    })
    vim.cmd('runtime plugin/render-markdown.lua')

    vim.api.nvim_create_autocmd('VimEnter', {
        once = true,
        callback = function()
            local buf = vim.api.nvim_get_current_buf()
            local source = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
            local function screen()
                vim.cmd('redraw!')
                local rows = {}
                for row = 1, vim.o.lines - 1 do
                    local cells = {}
                    for col = 1, vim.o.columns do
                        cells[#cells + 1] = vim.fn.screenstring(row, col)
                    end
                    rows[#rows + 1] = table.concat(cells)
                end
                return table.concat(rows, '\n')
            end
            local report = {}
            local function finish()
                report.source_unchanged = vim.deep_equal(source, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
                vim.fn.writefile({ vim.json.encode(report) }, vim.env.MERMAID_SCREEN_REPORT)
                vim.cmd('qa!')
            end
            -- Poll the actual screen instead of using fixed sleeps.
            local function wait_screen(predicate, on_ready)
                local attempts = 0
                local function poll()
                    local step_ok, step_err = xpcall(function()
                        attempts = attempts + 1
                        local current = screen()
                        if predicate(current) or attempts >= 120 then
                            on_ready(current)
                            return
                        end
                        vim.defer_fn(poll, 50)
                    end, debug.traceback)
                    if not step_ok then
                        fail(step_err)
                    end
                end
                vim.defer_fn(poll, 50)
            end
            local function has_preview(text)
                return text:find('┌───┴──┐', 1, true) ~= nil
            end
            local function no_preview(text)
                return not has_preview(text)
            end
            wait_screen(has_preview, function(preview)
                report.preview = preview
                markdown.disable()
                wait_screen(no_preview, function(disabled)
                    report.disabled = disabled
                    markdown.enable()
                    wait_screen(has_preview, function(reenabled)
                        report.reenabled = reenabled
                        vim.cmd('startinsert')
                        wait_screen(no_preview, function(insert)
                            report.insert = insert
                            finish()
                        end)
                    end)
                end)
            end)
        end,
    })
end, debug.traceback)

if not ok then
    fail(err)
end
