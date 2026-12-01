" hook_source {{{

lua << EOF
local lab_host = vim.uv.os_gethostname() == 'LaserLabLinux0'
if lab_host and not vim.g.loaded_dotfiles_typst_viewer then
    local directory = vim.fn.expand('~/.vim/plugin_dpp/typst-preview')
    dofile(directory .. '/viewer.lua')(directory, '192.168.1.5', 8000)
    vim.g.loaded_dotfiles_typst_viewer = true
end
require('typst-preview').setup({
    host = '127.0.0.1',
    port = lab_host and 0 or 8000,
    follow_cursor = false,
    extra_args = function(main_file)
        local root = vim.env.TYPST_ROOT or vim.fs.root(main_file, '.git')
        local args = {}
        if root then
            local fonts = vim.fs.joinpath(root, 'vendor', 'TypstKSlide', 'fonts')
            if vim.fn.isdirectory(fonts) == 1 then
                args = { '--font-path', fonts, '--ignore-system-fonts' }
            end
            if vim.fn.filereadable(vim.fs.joinpath(root, 'slides', 'plot-preview.typ')) == 1 then
                table.insert(args, '--input=study-preview=true')
            end
        end
        return args
    end,
})
EOF

" }}}
