" hook_source {{{

lua << EOF
local lab_host = vim.uv.os_gethostname() == 'LaserLabLinux0'
require('typst-preview').setup({
    host = lab_host and '192.168.1.5' or '127.0.0.1',
    port = 8000,
    open_cmd = lab_host and 'true %s' or nil,
    follow_cursor = false,
    extra_args = function(main_file)
        local root = vim.env.TYPST_ROOT or vim.fs.root(main_file, '.git')
        if root then
            local fonts = vim.fs.joinpath(root, 'vendor', 'TypstKSlide', 'fonts')
            if vim.fn.isdirectory(fonts) == 1 then
                return { '--font-path', fonts, '--ignore-system-fonts' }
            end
        end
        return {}
    end,
})
EOF

" }}}
