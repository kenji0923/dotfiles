-- tmux can leave Neovim unfocused for the entire preview session.
local api = vim.api
local servers = require('typst-preview.servers')
local utils = require('typst-preview.utils')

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
                -- Hidden imports do not reliably emit TextChanged on reload.
                if api.nvim_buf_is_loaded(buf) and api.nvim_buf_get_changedtick(buf) ~= tick then
                    local content = utils.get_buf_content(buf)
                    for _, server in ipairs(active) do
                        servers.update_memory_file(server, path, content)
                    end
                end
            end
        end
    end
end

if vim.g.typst_refresh_timer then vim.fn.timer_stop(vim.g.typst_refresh_timer) end
vim.g.typst_refresh_timer = vim.fn.timer_start(750, refresh, { ['repeat'] = -1 })
