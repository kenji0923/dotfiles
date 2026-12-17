-- Bridge the editor's live outline to the browser that displays this preview.
-- typst-preview.nvim calls visit() before listen() on the first open, then only
-- visit() when reopening the same preview. Tinymist still owns rendering and sync.
local function listen_source_jump(servers, server, tab, window)
    local api = vim.api
    local revision = 0
    servers.listen_scroll(server, function(event)
        if not api.nvim_tabpage_is_valid(tab) then return end
        local buffer = vim.fn.bufadd(event.filepath)
        vim.fn.bufload(buffer)
        vim.bo[buffer].buflisted = true

        local destination = window
        if not api.nvim_win_is_valid(destination) or api.nvim_win_get_tabpage(destination) ~= tab then
            destination = api.nvim_tabpage_get_win(tab)
        end
        for _, candidate in ipairs(api.nvim_tabpage_list_wins(tab)) do
            if api.nvim_win_get_buf(candidate) == buffer then
                destination = candidate
                break
            end
        end

        server.suppress = true
        revision = revision + 1
        local jump_revision = revision
        vim.defer_fn(function()
            if jump_revision == revision then server.suppress = false end
        end, 100)
        api.nvim_set_current_tabpage(tab)
        api.nvim_set_current_win(destination)
        if api.nvim_win_get_buf(destination) ~= buffer then
            api.nvim_win_set_buf(destination, buffer)
        end
        local row = math.max(1, math.min(api.nvim_buf_line_count(buffer), event.end_.row + 1))
        local line = api.nvim_buf_get_lines(buffer, row - 1, row, false)[1]
        local column = math.max(0, math.min(#line, event.end_.column - 1))
        api.nvim_win_set_cursor(destination, { row, column })
    end)
end

return function(directory, host, port, titles)
    local events = require('typst-preview.events')
    local utils = require('typst-preview.utils')
    local servers = require('typst-preview.servers')
    local init = servers.init
    local viewers = {}
    local python = vim.fn.expand('~/.local/share/typst-preview/venv/bin/python')
    if vim.fn.executable(python) == 0 then python = 'python3' end

    servers.init = function(path, mode, callback)
        -- The server opens asynchronously. Capture the caller's tab now.
        local tab = vim.api.nvim_get_current_tabpage()
        local window = vim.api.nvim_get_current_win()
        return init(path, mode, function(server)
            listen_source_jump(servers, server, tab, window)
            callback(server)
        end)
    end

    local function show(url)
        vim.api.nvim_echo({{'Typst preview  ' .. url}}, true, {})
    end

    utils.visit = function(link)
        local viewer = viewers[link]
        if viewer and viewer.url then
            local url = viewer.url
            vim.schedule(function() show(url) end)
        end
    end

    events.listen = function(server)
        local viewer = {path = server.path}
        viewers[server.link] = viewer
        local close = server.close
        server.close = function()
            viewer.closed = true
            viewers[server.link] = nil
            if viewer.job and not viewer.exited then
                pcall(vim.fn.chanclose, viewer.job, 'stdin')
            end
            close()
        end

        -- Keep the loopback preview usable on hosts without the Python viewer.
        local function fallback()
            viewer.url = 'http://' .. server.link
            vim.notify('Typst preview: using plain Tinymist. Check Python and aiohttp.', vim.log.levels.WARN)
            show(viewer.url)
        end
        if vim.fn.executable(python) == 0 then return fallback() end
        local output = ''
        local job = vim.fn.jobstart({
            python, directory .. '/relay.py', 'http://' .. server.link,
            '--host', host, '--port', tostring(port),
            '--title=' .. titles.name(server.path), '--mode=' .. server.mode,
        }, {
            on_stdout = function(_, lines)
                if viewer.url then return end
                output = output .. table.concat(lines, '\n')
                local url = output:match('^(http://[^\r\n]+)\r?\n')
                if url then
                    viewer.url = url
                    show(url)
                end
            end,
            on_stderr = function(_, lines)
                local message = vim.trim(table.concat(lines, '\n'))
                if message ~= '' then
                    vim.notify('Typst preview: ' .. message, vim.log.levels.WARN)
                end
            end,
            on_exit = function()
                viewer.exited = true
                if not viewer.closed then fallback() end
            end,
        })
        if job <= 0 then return fallback() end

        viewer.job = job
        server.refresh_browser = function()
            if not viewer.closed and not viewer.exited then
                vim.fn.chansend(job, '{"refresh":true}\n')
            end
        end

        server.listenerss.outline = server.listenerss.outline or {}
        table.insert(server.listenerss.outline, function(event)
            if not viewer.closed and not viewer.exited then
                vim.fn.chansend(job, vim.json.encode({items = event.items}) .. '\n')
            end
        end)
    end

    titles.on_change(function(path, title)
        for _, viewer in pairs(viewers) do
            if viewer.path == path and viewer.job and not viewer.exited then
                vim.fn.chansend(viewer.job, vim.json.encode({ title = title }) .. '\n')
            end
        end
    end)
end
