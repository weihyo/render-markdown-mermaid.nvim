# render-markdown-mermaid.nvim

## Scope

This plugin returns marks from a render-markdown.nvim custom handler. Meruni owns Mermaid parsing and Unicode layout. render-markdown.nvim owns extmarks, modes and toggles. Do not call its setup from plugin code, import private modules, or replace glyphs in Meruni's output.

## Runtime contract

- Require Neovim >= 0.11.5 with LuaJIT, render-markdown.nvim >= 8.14.0, and the Markdown Tree-sitter parser.
- Render unindented, closed, top-level Mermaid fences (case-insensitive info string) in top-level Markdown trees, including Markdown injections in non-Markdown host filetypes. Do not change source text.
- Lay out for the narrowest non-floating window in the current tab (or the narrowest floating window when the buffer is only shown in floats). Map UTF-8 byte ranges and roles to highlight chunks. If the diagram does not fit, including Neovim's display width, keep the source. Do the same for errors and, unless `allow_warnings = true`, diagnostics. Report reasons through info/health, not notifications on every parse.
- Cache parsed diagrams by source and layout results by width. Only the shared LRU owns native handles. Close them on eviction and disposal. Live buffers may keep independent Lua results.
- Deduplicate sources and process visible fences first. Schedule bounded batches after the handler returns; never apply stale work after edits, detach or setup. A native call is synchronous and subject to Meruni's resource limits.
- Use only public render requests (`api.get(buf)` and `api.render({ buf = buf })`) with bounded retries until parse acknowledges completion, pausing while the buffer is not shown in the current tab. Recover on `BufWinEnter`/`WinEnter`/`TabEnter`/`ModeChanged` after hidden buffers, non-rendering modes or tabs of different widths.

## Distribution

Only an explicit installation may download a module. Pin the release and all platform SHA-256 values together in `lua/render_markdown_mermaid/native.lua`. Verify the staged download before replacing a file and verify again before loading by absolute path. Do not change `package.cpath` or load a standalone Lua 5.4 module. Do not commit native binaries. Keep the corresponding Meruni license notices with any redistribution.

## Checks

- Contributor tools: Make, hk >= 2.17.0, uv, Python 3 and StyLua. Run `hk install` for the local hook. Use `make install` to install the pinned Meruni module for the test Neovim.
- Run `make check` for read-only repository checks and Lua tests. Use `hk fix --all --no-stage` separately; review changes and stage manually. Preserve Markdown prose wrapping. Do not rely on personal configuration repositories.
- For runtime changes, set `NVIM_TEST_RTP` to a render-markdown.nvim checkout and run `make integration terminal` on macOS/Linux. Use `NVIM` to select a Neovim executable. Test long-debounce refresh separately from zero-debounce toggle tests. The Python terminal suite verifies real cells, Chinese footers, toggles, insert mode and unchanged source.
- CI covers Linux, macOS and Windows with the published LuaJIT module. The PTY test is Unix-only. Before distribution, verify the minimum supported Neovim and render-markdown versions and a fresh install. Report only platforms actually tested.

## Contribution workflow

Follow [contribution-flow](.agents/skills/contribution-flow/SKILL.md) for branches, changelog updates, commits, PRs, pre-merge squash-rebase and merge authorization.
