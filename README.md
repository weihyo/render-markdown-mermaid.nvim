# render-markdown-mermaid.nvim

> [!NOTE]
> This repository is archived and no longer maintained. For Neovim 0.13+, use [mdlive.nvim](https://github.com/weihyo/mdlive.nvim), an in-place Markdown renderer with built-in optional [Meruni](https://github.com/weihyo/meruni) Mermaid previews.
>
> Existing releases remain available if you stay on `render-markdown.nvim` or Neovim 0.11/0.12.

Preview Mermaid diagrams as Unicode text above their Markdown fences in Neovim. [Meruni](https://github.com/weihyo/meruni) lays out each diagram for the available columns. [render-markdown.nvim](https://github.com/MeanderingProgrammer/render-markdown.nvim) displays the preview and controls toggles and render modes. The original Markdown stays editable.

## Example

Source in Markdown:

````markdown
```mermaid
sequenceDiagram
    participant A as Client
    participant B as Server
    A->>B: Request
    B-->>A: Response
```
````

Preview rendered above the fence with semantic highlight groups:

```text
┌────────┐ ┌────────┐
│ Client │ │ Server │
└────┬───┘ └────┬───┘
     │          │
     │ Request  │
     ├─────────▶│
     │          │
     │ Response │
     │◄╌╌╌╌╌╌╌╌╌┤
     │          │
┌────┴───┐ ┌────┴───┐
│ Client │ │ Server │
└────────┘ └────────┘
```

## Requirements

- Neovim >= 0.11.5 with LuaJIT.
- render-markdown.nvim >= 8.14.0. Version 8.15.0 adds per-buffer `api.get(buf)` checks.
- The Markdown Tree-sitter parser. Install `markdown_inline` too for normal render-markdown functionality. You do not need a Mermaid parser.
- macOS or glibc Linux on arm64 or x86-64, or Windows x86-64.
- `curl` for installation. Neovim 0.11 also needs `shasum` on macOS, `sha256sum` on Linux, or `certutil.exe` on Windows to verify the binary. Neovim 0.12+ verifies it directly.

**Upgrading:** remove `node`, `timeout`, `max_concurrent` and any experimental `backend` option from `setup()`. Run `:MeruniInstall` once after updating. Node.js, npm and a local compiler are not required.

## Installation

Add the extension to your existing render-markdown configuration. This lazy.nvim example installs the pinned LuaJIT module on updates and preserves any previous Markdown handler:

```lua
{
    'MeanderingProgrammer/render-markdown.nvim',
    dependencies = {
        {
            'weihyo/render-markdown-mermaid.nvim',
            build = function()
                require('render_markdown_mermaid').install()
            end,
        },
    },
    opts = function(_, opts)
        local mermaid = require('render_markdown_mermaid')
        mermaid.setup()
        opts.custom_handlers = opts.custom_handlers or {}
        local previous = opts.custom_handlers.markdown
        opts.custom_handlers.markdown = {
            extends = true,
            parse = function(ctx)
                local marks = previous and previous.parse(ctx) or {}
                vim.list_extend(marks, mermaid.parse(ctx))
                return marks
            end,
        }
    end,
}
```

If you manage plugins directly, put both plugins on `runtimepath`, run `:MeruniInstall`, then register `mermaid.parse` in your existing render-markdown setup. Do not call render-markdown setup twice. For a local checkout, replace the extension's repository string in the dependency table with `dir = vim.fn.expand('~/Projects/render-markdown-mermaid.nvim')`.

### Module installation

The installer downloads one LuaJIT module for the current Neovim process from [Meruni releases](https://github.com/weihyo/meruni/releases). It verifies the SHA-256 pinned in [native.lua](lua/render_markdown_mermaid/native.lua) before moving the file into a versioned directory under `stdpath('data')/render-markdown-mermaid`. It reuses an existing verified file. The loader checks the digest before loading by absolute path. Installation also renders a test diagram.

Rendering and health checks never download files. A missing or invalid module leaves the source visible. Run `:MeruniInstall` to repair it and refresh tracked buffers. Do not substitute the standalone Lua 5.4 module: it exports the same symbol but uses a different ABI.

## Usage

Open a Markdown file containing a closed, unindented fence:

````markdown
```mermaid
flowchart LR; A[客户端] -->|请求| B[服务端]
```
````

The narrowest non-floating window showing this buffer in the current tab sets the available width (falling back to the narrowest floating window when the buffer is only shown in floats). Try resizing a split: the example fits in 27 columns, shortens its arrow at 26, and shows only the source at 25. Widening the window restores the preview. Glyph appearance and ambiguous-width characters depend on the terminal and font.

On the first pass, the plugin queues uncached diagrams, starting with visible fences. Meruni runs on Neovim's main thread after the parse callback. The plugin yields between diagrams in long batches; individual native calls are synchronous. Meruni's resource limits apply, including 4,096 input bytes per diagram.

Use render-markdown's global and buffer toggles. The preview uses `conceal = false`, so entering the fence does not hide it. Leaving the configured render modes does. If layout finishes while a buffer is hidden or in a non-rendering mode, returning to it requests a refresh.

Only top-level fences in top-level Markdown trees are supported. The language name is case-insensitive. Top-level Markdown injections in other filetypes are supported. Unclosed fences, indented fences, list or quote fences and nested Markdown examples remain source-only. The same applies to errors, unsupported syntax, layouts that cannot fit and, by default, warnings.

## Existing custom handlers

There is only one `custom_handlers.markdown` slot. `extends = true` preserves the built-in handler; it does not combine third-party handlers.

Explicitly combine your own parser with this extension:

```lua
local mermaid = require('render_markdown_mermaid')

local function parse(ctx)
    local marks = my_code_frame_parser(ctx)
    vim.list_extend(marks, mermaid.parse(ctx))
    return marks
end

require('render-markdown').setup({
    custom_handlers = {
        markdown = { extends = true, parse = parse },
    },
})
```

Here `my_code_frame_parser` is your existing function returning render-markdown marks. Pass `ctx` unchanged, including its `last` field when present. The extension does not invoke render-markdown setup or manage extmarks itself.

## Configuration

All options are optional:

```lua
require('render_markdown_mermaid').setup({
    cache_size = 128,
    allow_warnings = false,
    highlights = {
        border = 'RenderMarkdownMermaidBorder',
        text = 'RenderMarkdownMermaidText',
        edge = 'RenderMarkdownMermaidEdge',
        edgeLabel = 'RenderMarkdownMermaidEdgeLabel',
        title = 'RenderMarkdownMermaidTitle',
        none = 'RenderMarkdownMermaidNone',
    },
})
```

- `cache_size`: maximum number of sources in the shared LRU cache. Each entry retains the parsed diagram and its last result. Width changes reuse the parse. Eviction closes the diagram; live buffers keep their displayed results.
- `allow_warnings`: when `false`, a diagnostic such as an omitted icon leaves the source visible without a preview. When `true`, the plugin displays the result and records warnings in `:MermaidPreviewInfo`.
- `highlights`: map semantic roles to Neovim highlight groups. The plugin uses the frame's UTF-8 byte ranges, not terminal column indices.

Default highlight groups are defined with `default = true` and refreshed on `ColorScheme`:

| Highlight group                  | Default link |
| -------------------------------- | ------------ |
| `RenderMarkdownMermaidBorder`    | `Comment`    |
| `RenderMarkdownMermaidText`      | `Normal`     |
| `RenderMarkdownMermaidEdge`      | `Operator`   |
| `RenderMarkdownMermaidEdgeLabel` | `Special`    |
| `RenderMarkdownMermaidTitle`     | `Title`      |
| `RenderMarkdownMermaidNone`      | `Normal`     |

Calling `setup()` again discards pending work and clears the cache. Editing unrelated prose or moving a fence does not invalidate a cached diagram. With render-markdown 8.14.0, use debounce <= 1500 ms so a forced refresh can get through. Version 8.15.0 skips debounce on forced API refreshes.

## Diagnostics

- `:MeruniInstall`: install or verify the module, test it, and refresh tracked previews.
- `:checkhealth render_markdown_mermaid`: check Neovim, render a sample diagram, and check the public render-markdown API and Markdown parser.
- `:MermaidPreviewInfo`: inspect fence line numbers, layout states, diagram and window widths, warnings, errors and refresh failures.
- `:MermaidPreviewRetry`: clear the shared cache and retry layouts for tracked buffers. This does not download files or re-enable disabled rendering.

The Lua equivalents are `require('render_markdown_mermaid').install()`, `.info(buf)` and `.retry()`. The buffer argument is optional. See `:help render-markdown-mermaid` for offline documentation.

## Development and verification

Use Make, hk >= 2.17.0, uv, Python 3 and StyLua. Set `NVIM` to select a particular Neovim executable. The test targets require a Markdown parser and an installed Meruni module.

```sh
hk install
make install   # Explicitly download or reuse the verified module.
make check     # Read-only repository checks and Lua tests.

export NVIM_TEST_RTP="/path/to/render-markdown.nvim:/path/to/parser-runtime"
make integration terminal
```

`make integration` checks real extmarks, split resizing, semantic highlights, handler composition, toggles and hidden-buffer recovery. It runs a separate long-debounce case. `make terminal` uses Python's standard library and a real PTY on macOS or Linux to check Chinese footers, toggles, insert mode and unchanged source. On Windows, use the headless commands from [CI](.github/workflows/ci.yml) with semicolon-separated runtime paths.

Run `hk fix --all --no-stage` separately for formatting, then review the diff. The pre-commit hook stops if it changes files and does not stage fixes. Before distributing a version, test a fresh installation and the minimum supported Neovim and render-markdown versions.

## License

The plugin is [MIT licensed](LICENSE). Meruni binaries are distributed separately. If you redistribute a module, include `meruni-licenses.txt` from the matching Meruni release.
