local host = '127.0.0.1'
local directory = vim.g.dotfiles_vim_dir .. '/plugin_dpp/typst-preview'
local titles = dofile(directory .. '/titles.lua')
titles.setup()
-- The SSH relay uses Unix file locking. Use the native viewer on Windows.
if vim.fn.has('win32') == 0 and not vim.g.loaded_dotfiles_typst_viewer then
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
