vim.opt.runtimepath:prepend(vim.fn.getcwd())
vim.cmd('runtime plugin/render_markdown_mermaid.lua')
vim.cmd('MeruniInstall')
