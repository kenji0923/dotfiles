set runtimepath^=~/.vim runtimepath+=~/.vim/after
let &packpath = &runtimepath
if has('win32')
    source ~/_vimrc
else
    source ~/.vimrc
endif

" dpp's cached runtimepath can omit the site directory on first setup.
lua vim.opt.runtimepath:prepend(vim.fn.stdpath('data') .. '/site')

set termguicolors
colorscheme kanagawa-dragon
