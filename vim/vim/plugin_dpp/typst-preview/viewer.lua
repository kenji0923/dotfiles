-- Bridge the editor's live outline to the browser that displays this preview.
-- typst-preview.nvim calls visit() before listen() on the first open, then only
-- visit() when reopening the same preview. Tinymist still owns rendering and sync.
return function(directory, host, port)
    local events = require('typst-preview.events')
    local utils = require('typst-preview.utils')
    local listen = events.listen
    local viewers = {}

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
        listen(server)
        local viewer = {}
        viewers[server.link] = viewer
        local output = ''
        local title = vim.fs.basename(server.path)
        if title == 'main.typ' then
            title = vim.fs.basename(vim.fs.dirname(server.path))
        end
        local job = vim.fn.jobstart({
            'python3', directory .. '/relay.py', 'http://' .. server.link,
            '--host', host, '--port', tostring(port),
            '--title=' .. title, '--mode=' .. server.mode,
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
            on_exit = function(_, code)
                viewer.exited = true
                viewer.url = nil
                if not viewer.closed and code ~= 0 then
                    vim.notify('Typst preview viewer exited (' .. code .. ')', vim.log.levels.ERROR)
                end
            end,
        })
        if job <= 0 then
            viewers[server.link] = nil
            vim.notify('Could not start the Typst preview viewer with python3', vim.log.levels.ERROR)
            return
        end

        local close = server.close
        server.close = function()
            viewer.closed = true
            viewers[server.link] = nil
            if not viewer.exited then
                pcall(vim.fn.chanclose, job, 'stdin')
            end
            close()
        end

        server.listenerss.outline = server.listenerss.outline or {}
        table.insert(server.listenerss.outline, function(event)
            if not viewer.closed and not viewer.exited then
                vim.fn.chansend(job, vim.json.encode({items = event.items}) .. '\n')
            end
        end)
    end
end
