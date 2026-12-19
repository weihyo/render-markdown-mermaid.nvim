# Changelog

## Unreleased

### Bug fixes

- Background refreshes no longer re-render buffers at the full terminal width after switching to another tabpage, and switching tabs now updates previews in unfocused splits to match the active tab's window width.
- Markdown buffers shown only in floating windows now lay out previews against the narrowest floating window width instead of falling back to the full terminal width.

## [0.3.0]

### Breaking changes

- Replace the Node.js worker bridge and bundled `lovely-mermaid` renderer with the native Meruni `v0.1.1` LuaJIT module; remove `node`, `timeout`, `max_concurrent`, and experimental `backend` options from `setup()`. Upgrading from `v0.2.0`: remove those options from `setup()`, run `:MeruniInstall` once (or use the plugin manager build hook), and verify with `:checkhealth render_markdown_mermaid`. Node.js, npm, and a local compiler are no longer required.
- Require Neovim `>= 0.11.5` with LuaJIT on macOS (`arm64` / `x86-64`), glibc Linux (`arm64` / `x86-64`), or Windows (`x86-64`). Users on unsupported platforms should pin `v0.2.0`.

### New features

- Add `:MeruniInstall` to download the pinned Meruni LuaJIT module and verify its SHA-256 digest before installation; opening documents and running health checks never download files automatically.
- Add width-aware Mermaid layouts that reuse parsed diagrams and adapt previews to the narrowest non-floating window showing the buffer in the current tab.

### Improvements

- Process visible diagrams first in bounded batches and enforce Meruni's 4,096-byte per-diagram input limit, falling back to Markdown source when a complete layout cannot fit or the native module is unavailable.

## [0.2.0]

### New features

- Add pooled on-demand Node.js `--worker` processes with per-request timeouts and automatic idle shutdown to avoid cold-start overhead while isolating hangs and crashes.
- Add semantic highlight mapping for span roles (`RenderMarkdownMermaidBorder`, `RenderMarkdownMermaidText`, `RenderMarkdownMermaidEdge`, `RenderMarkdownMermaidEdgeLabel`, `RenderMarkdownMermaidTitle`, and `RenderMarkdownMermaidNone`), refreshed automatically on `ColorScheme`.
- Add the `allow_warnings` option, formatted `:MermaidPreviewInfo` width diagnostics, autoloaded user commands, a bridge smoke test in `:checkhealth render_markdown_mermaid`, and `:help render-markdown-mermaid` Vimdoc.

### Improvements

- Recover previews automatically when conversion completes while a buffer is hidden, in a non-rendering mode, or across tabs of different widths, and pass `buf` to `render-markdown.nvim`'s `api.get(buf)` when supported (`>= 8.15.0`).
- Prioritize visible viewport fences and ignore floating windows when calculating available width.

### Bug fixes

- Top-level fences indented by 1 to 3 spaces are now rejected consistently, `mermaid` info strings match case-insensitively, top-level Markdown injections in non-Markdown hosts are rendered, and omitted `ctx.last` values are handled without error.

## [0.1.0]

### New features

- Initial release rendering Unicode Mermaid previews above Markdown fences via `render-markdown.nvim`'s public custom-handler API using a prebuilt JavaScript bridge (`lovely-mermaid@0.3.3`).
- Add asynchronous conversion, source-based caching, bounded concurrency, cancellation and stale-result protection, source fallback on errors or narrow windows, health checks, status inspection, and explicit retry commands.
