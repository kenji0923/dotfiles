local lab_host = vim.uv.os_gethostname() == 'LaserLabLinux0'
local directory = vim.fn.expand('~/.vim/plugin_dpp/typst-preview')
local titles = dofile(directory .. '/titles.lua')
titles.setup()
if lab_host and not vim.g.loaded_dotfiles_typst_viewer then
    dofile(directory .. '/viewer.lua')(directory, '192.168.1.5', 8000, titles)
    vim.g.loaded_dotfiles_typst_viewer = true
end
require('typst-preview').setup({
    host = '127.0.0.1',
    port = lab_host and 0 or 8000,
    follow_cursor = false,
    get_root = titles.root,
    extra_args = titles.typst_args,
})
dofile(directory .. '/refresh.lua')
