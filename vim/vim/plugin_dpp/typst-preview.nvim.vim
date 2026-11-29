" hook_source {{{

lua << EOF
local lab_host = vim.uv.os_gethostname() == 'LaserLabLinux0'
local open_cmd
if lab_host then
    -- The plugin substitutes the URL after binding. $NVIM identifies the editor that started it.
    local echo_url = "nvim_echo([['Typst preview  %s']], v:true, {})"
    open_cmd = vim.fn.shellescape(vim.v.progpath) .. ' --server "$NVIM" --remote-expr '
        .. vim.fn.shellescape(echo_url)
end
require('typst-preview').setup({
    host = lab_host and '192.168.1.5' or '127.0.0.1',
    port = 8000,
    open_cmd = open_cmd,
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
