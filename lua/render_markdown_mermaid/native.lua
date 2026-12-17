-- The installer and loader trust only the five LuaJIT assets pinned here.
-- Never search package.cpath: the separate Lua 5.4 module exports the same symbol.
local M = { version = 'v0.1.1' }
local max_bytes = 4 * 1024 * 1024
local digests = {
    ['aarch64-linux-gnu.so'] = '1b05e1c8fbeda5a567a6963ff555b48eb06e66d269ab1d8bf7532b79574236b4',
    ['x86_64-linux-gnu.so'] = 'b1560baf3c14ff04ad853556e9861eb31c6a386c64d2e96acaa80a8331a05bea',
    ['aarch64-macos.so'] = '9367e78de0186316d732a36fc68aa8b41c441722f0de1ec21ea2d0776c125157',
    ['x86_64-macos.so'] = '32f5606c91b8a2b3708d59c7a4e99ec59992c743579f0945a50d6b8567540c0c',
    ['x86_64-windows-gnu.dll'] = '78e1f3f9195e877cb720a2042fa6bffd8313ea3c51b57e54e818558962f9525e',
}

local function asset()
    if not jit then
        error('Meruni requires Neovim with LuaJIT', 0)
    end
    local os = ({ OSX = 'macos.so', Linux = 'linux-gnu.so', Windows = 'windows-gnu.dll' })[jit.os]
    local arch = ({ arm64 = 'aarch64', x64 = 'x86_64' })[jit.arch]
    local target = arch and os and arch .. '-' .. os
    if not digests[target] then
        error('No Meruni LuaJIT module for ' .. jit.os .. '/' .. jit.arch, 0)
    end
    if jit.os == 'Linux' then
        local glibc = pcall(function()
            local ffi = require('ffi')
            ffi.cdef('const char *gnu_get_libc_version(void);')
            return ffi.C.gnu_get_libc_version()
        end)
        if not glibc then
            error('Meruni requires glibc on Linux', 0)
        end
    end
    local name = 'meruni-luajit-' .. M.version .. '-' .. target
    local path = vim.fs.joinpath(vim.fn.stdpath('data'), 'render-markdown-mermaid', M.version, name)
    return path, digests[target], name
end

local function run(command, timeout)
    local result = vim.system(command, { text = true, timeout = timeout }):wait()
    if result.code ~= 0 then
        error(('%s failed (%d): %s'):format(command[1], result.code, vim.trim(result.stderr or '')), 0)
    end
    return result.stdout
end

local function verified(path, digest)
    local stat = vim.uv.fs_lstat(path)
    if not stat or stat.type ~= 'file' or stat.size == 0 or stat.size > max_bytes then
        return false
    end
    if vim.fn.has('nvim-0.12') == 1 then
        return vim.fn.sha256(vim.fn.readblob(path)) == digest
    end
    -- Neovim 0.11 sha256() treats binary input as a NUL-terminated string.
    local command = { 'sha256sum', path }
    if jit.os == 'OSX' then
        command = { 'shasum', '-a', '256', path }
    elseif jit.os == 'Windows' then
        command = { 'certutil.exe', '-hashfile', path, 'SHA256' }
    end
    for line in run(command, 5000):gmatch('[^\r\n]+') do
        local hash = line:match('^%x+')
        if hash and hash:lower() == digest then
            return true
        end
    end
    return false
end

-- Explicit install only. Stage beside the destination so an interrupted download
-- or a digest mismatch never replaces a working library.
function M.install()
    local path, digest, name = asset()
    if verified(path, digest) then
        return path
    end
    vim.fn.mkdir(vim.fs.dirname(path), 'p')
    local fd, tmp = assert(vim.uv.fs_mkstemp(path .. '.XXXXXX'))
    vim.uv.fs_close(fd)
    local ok, err = pcall(function()
        run({
            jit.os == 'Windows' and 'curl.exe' or 'curl',
            '-q',
            '-fsSL',
            '--proto',
            '=https',
            '--connect-timeout',
            '15',
            '--max-time',
            '120',
            '--max-filesize',
            tostring(max_bytes),
            '--output',
            tmp,
            'https://github.com/weihyo/meruni/releases/download/' .. M.version .. '/' .. name,
        }, 125000)
        if not verified(tmp, digest) then
            error('Meruni SHA-256 mismatch: ' .. name, 0)
        end
    end)
    if not ok then
        vim.uv.fs_unlink(tmp)
        error(err, 0)
    end
    local moved, reason = vim.uv.fs_rename(tmp, path)
    if not moved then
        -- Another installer may already have installed and loaded the DLL.
        vim.uv.fs_unlink(tmp)
        if not verified(path, digest) then
            error(reason, 0)
        end
    end
    return path
end

local loaded

function M.load()
    if not loaded then
        local path, digest = asset()
        if not verified(path, digest) then
            error('Missing or invalid Meruni module. Run :MeruniInstall (' .. path .. ')', 0)
        end
        local open, err = package.loadlib(path, 'luaopen_meruni_native')
        if not open then
            error('Cannot load Meruni: ' .. err, 0)
        end
        loaded = open()
    end
    return loaded
end

function M.check()
    local frame = M.load().render('graph LR\nA-->B', { columns = 80 })
    if frame.error or #frame.lines == 0 then
        error('Meruni smoke test failed: ' .. (frame.error and frame.error.message or 'empty diagram'), 0)
    end
end

return M
