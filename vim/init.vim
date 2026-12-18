if has('win32')
    let s:config = substitute(expand('<sfile>:p:h'), '\\', '/', 'g')
    let g:dotfiles_vim_dir = s:config . '/vim'
else
    let g:dotfiles_vim_dir = expand('~/.vim')
endif
execute 'set runtimepath^=' . fnameescape(g:dotfiles_vim_dir)
execute 'set runtimepath+=' . fnameescape(g:dotfiles_vim_dir . '/after')
let &packpath = &runtimepath
if has('win32')
    execute 'source ' . fnameescape(s:config . '/vimrc')
else
    source ~/.vimrc
endif

" dpp's cached runtimepath can omit the site directory on first setup.
lua vim.opt.runtimepath:prepend(vim.fn.stdpath('data') .. '/site')

set termguicolors
" The theme is only available after dpp has built its first state.
if !empty(globpath(&runtimepath, 'colors/kanagawa-dragon.vim'))
    colorscheme kanagawa-dragon
endif

" Optional WordSync runtime. Keep the dpp checkout and personal dictionary separate.
let s:sync_dir = expand('~/.local/share/skkeleton-sync')
if filereadable(s:sync_dir . '/incoming.json') && filereadable(s:sync_dir . '/runtime/denops/skkeleton/main.ts')
    execute 'set runtimepath^=' . fnameescape(s:sync_dir . '/runtime')
    let s:sync_script = fnamemodify(resolve(expand('<sfile>:p')), ':h:h') . '/script/corvusskk-sync/skkeleton_sync.py'
    function! s:sync_error(job_id, lines, event) abort
        if len(a:lines) > 1
            echohl WarningMsg
            echom 'WordSync: ' . a:lines[-2]
            echohl None
        endif
    endfunction
    function! s:sync_words(...) abort
        if get(s:, 'sync_job', 0) > 0 && jobwait([s:sync_job], 0)[0] == -1
            return
        endif
        let s:sync_job = jobstart(['python3', '-B', s:sync_script], {
                    \ 'stderr_buffered': v:true,
                    \ 'on_stderr': function('s:sync_error')
                    \ })
    endfunction
    command! SkkSync call s:sync_words()
    augroup skkeleton_word_sync
        autocmd!
        autocmd VimEnter * call s:sync_words()
        " Short editing sessions may finish before the next timer tick.
        autocmd VimLeavePre * call jobstart(['python3', '-B', s:sync_script], {'detach': v:true})
    augroup END
    call timer_start(300000, function('s:sync_words'), {'repeat': -1})
endif
