local host = '127.0.0.1'
local directory = vim.fn.expand('~/.vim/plugin_dpp/typst-preview')
local titles = dofile(directory .. '/titles.lua')
titles.setup()
if not vim.g.loaded_dotfiles_typst_viewer then
    dofile(directory .. '/viewer.lua')(directory, host, 8000, titles)
    vim.g.loaded_dotfiles_typst_viewer = true
end
require('typst-preview').setup({
    host = host,
    port = 0, -- Only the viewer needs a predictable port for SSH forwarding.
    follow_cursor = false,
    get_root = titles.root,
    extra_args = titles.typst_args,
})
dofile(directory .. '/refresh.lua')
