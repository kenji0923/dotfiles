-- Keep imports in sync even when a tmux window has no focus. Tinymist can
-- retain old editor overlays across a failed build or a hidden-buffer reload.
local api = vim.api
local servers = require('typst-preview.servers')
local utils = require('typst-preview.utils')
local config = require('typst-preview.config')
local states = setmetatable({}, { __mode = 'k' })
local quiet_ms = 750

local function observe(server)
    if states[server] then return states[server] end
    local state = { root = config.opts.get_root(server.path), pending = true }
    states[server] = state
    local listeners = server.listenerss
    listeners.compileStatus = listeners.compileStatus or {}
    -- The plugin dispatches with pairs(). Replace our own callback on reload.
    listeners.compileStatus.dotfiles_refresh = function(event)
        state.last = vim.uv.now()
        state.status = event.kind
        if event.kind == 'CompileError' then
            state.redraw = true
        elseif event.kind == 'CompileSuccess' then
            state.retried = false
        end
    end
    return state
end

local function sync(server, state)
    -- An empty sync can be a no-op in Tinymist, even after a failed build.
    -- Include the entry point and loaded imports, and drop unloaded overrides.
    local files = vim.empty_dict()
    for _, buf in ipairs(api.nvim_list_bufs()) do
        if api.nvim_buf_is_loaded(buf) and vim.bo[buf].buftype == '' then
            local path = api.nvim_buf_get_name(buf)
            if path:match('%.typ$') and vim.fs.relpath(state.root, path)
                    and (vim.bo[buf].modified or vim.fn.getbufvar(buf, '&autoread') == 1) then
                files[path] = utils.get_buf_content(buf)
            end
        end
    end
    state.pending = false
    state.status = nil
    server.write(vim.json.encode({ event = 'syncMemoryFiles', files = files }) .. '\n')
end

local function changed(path, external)
    for _, server in ipairs(servers.get_all()) do
        local state = observe(server)
        if vim.fs.relpath(state.root, path) then
            state.pending = true
            state.retried = false
            if external then state.redraw = true end
        end
    end
end

local group = api.nvim_create_augroup('DotfilesTypstRefresh', { clear = true })
api.nvim_create_autocmd({ 'BufWritePost', 'BufUnload', 'FileChangedShellPost' }, {
    group = group, pattern = '*.typ',
    callback = function(ev)
        changed(api.nvim_buf_get_name(ev.buf), ev.event == 'FileChangedShellPost')
    end,
})

local function refresh()
    local active = servers.get_all()
    if #active == 0 or vim.fn.getcmdtype() ~= '' then return end
    for _, server in ipairs(active) do
        if server.suppress then return end -- A source jump is in progress.
    end
    for _, buf in ipairs(api.nvim_list_bufs()) do
        if api.nvim_buf_is_loaded(buf) and vim.bo[buf].buftype == ''
                and not vim.bo[buf].modified and vim.fn.getbufvar(buf, '&autoread') == 1 then
            local path = api.nvim_buf_get_name(buf)
            if path:match('%.typ$') and vim.fn.filereadable(path) == 1 then
                local tick = api.nvim_buf_get_changedtick(buf)
                vim.cmd('silent checktime ' .. buf)
                if api.nvim_buf_is_loaded(buf) and api.nvim_buf_get_changedtick(buf) ~= tick then
                    changed(path, true)
                end
            end
        end
    end
    for _, server in ipairs(active) do
        local state = observe(server)
        local idle = state.last and vim.uv.now() - state.last >= quiet_ms
        if state.pending then
            sync(server, state)
        elseif idle and state.status == 'CompileError' and not state.retried then
            -- One retry only. A real syntax error must not trigger a loop.
            state.retried = true
            sync(server, state)
        elseif idle and state.status == 'CompileSuccess' and state.redraw then
            state.redraw = false
            if server.refresh_browser then server.refresh_browser() end
        end
    end
end

api.nvim_create_user_command('TypstPreviewRefresh', function()
    local active = servers.get_all()
    if #active == 0 then return vim.notify('No Typst preview running') end
    for _, server in ipairs(active) do
        local state = observe(server)
        state.pending, state.redraw, state.retried = true, true, false
    end
    refresh()
end, { desc = 'Resync running Typst previews and request a full render' })

if vim.g.typst_refresh_timer then vim.fn.timer_stop(vim.g.typst_refresh_timer) end
vim.g.typst_refresh_timer = vim.fn.timer_start(quiet_ms, refresh, { ['repeat'] = -1 })
