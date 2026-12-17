local native = require('render_markdown_mermaid.native')

local M = {}

local function failure(err)
    if err.code == 'no_fit' then
        return { status = 'too_wide', message = ('Diagram does not fit in %d columns'):format(err.columns) }
    end
    local message = ('%s: %s'):format(err.code, err.message)
    if err.expected then
        message = message .. ' (expected ' .. err.expected .. ')'
    elseif err.resource then
        message = ('%s (%s: %d)'):format(message, err.resource, err.maximum)
    end
    return { status = 'error', message = message }
end

-- A Diagram owns its source. Only the frame, not the parse, depends on the window.
function M.render(source, columns, diagram, options)
    diagram = diagram or native.load().parse(source)
    if diagram.error then
        return failure(diagram.error)
    end
    local frame = diagram:render({ columns = columns })
    if frame.error then
        return failure(frame.error), diagram
    end
    local warnings
    if #frame.diagnostics > 0 then
        warnings = {}
        for i, diagnostic in ipairs(frame.diagnostics) do
            warnings[i] = diagnostic.message
        end
        if not options.allow_warnings then
            return { status = 'error', message = 'Mermaid warnings: ' .. table.concat(warnings, '; ') }, diagram
        end
    end
    local virt_lines, width = {}, 0
    for i, line in ipairs(frame.lines) do
        local row = {}
        for j, span in ipairs(line.spans) do
            -- Meruni offsets are zero-based, half-open UTF-8 byte ranges.
            row[j] = { line.text:sub(span[1] + 1, span[2]), options.highlights[span[3]] }
        end
        virt_lines[i] = row
        width = math.max(width, vim.fn.strdisplaywidth(line.text))
    end
    local result = {
        status = 'ready',
        virt_lines = virt_lines,
        width = width,
        ambiwidth = vim.o.ambiwidth,
        warnings = warnings,
    }
    return result, diagram
end

-- Neovim may give box drawing characters a different width from Meruni.
function M.width(result)
    if result.ambiwidth ~= vim.o.ambiwidth then
        local width = 0
        for _, row in ipairs(result.virt_lines) do
            local parts = {}
            for i, chunk in ipairs(row) do
                parts[i] = chunk[1]
            end
            width = math.max(width, vim.fn.strdisplaywidth(table.concat(parts)))
        end
        result.width, result.ambiwidth = width, vim.o.ambiwidth
    end
    return result.width
end

return M
