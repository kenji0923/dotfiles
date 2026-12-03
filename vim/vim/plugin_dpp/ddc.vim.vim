" hook_add {{{

call ddc#custom#patch_global(#{
	    \	ui: 'pum',
	    \   autoCompleteEvents: [
	    \     'InsertEnter', 'TextChangedI', 'TextChangedP', 'CmdlineChanged',
	    \   ]
	    \ })

call pum#set_option(#{
	    \	max_height: 30,
	    \	max_width: 100
	    \ })

if has('nvim')
    function! s:set_pum_highlights() abort
	highlight DotfilesPumNormal guifg=#e7e9ee guibg=#303a4a
	highlight DotfilesPumSelected guifg=#ffffff guibg=#466489
	highlight DotfilesPumBorder guifg=#8ba4b0 guibg=#303a4a
    endfunction

    augroup dotfiles_pum_highlights
	autocmd!
	autocmd ColorScheme * call s:set_pum_highlights()
    augroup END
    call s:set_pum_highlights()

    call pum#set_option(#{
	    \   blend: 0,
	    \   border: map(['╭', '─', '╮', '│', '╯', '─', '╰', '│'],
	    \       {_, char -> [char, 'DotfilesPumBorder']}),
	    \   padding: v:true,
	    \   offset_row: 1,
	    \   offset_cmdrow: 1,
	    \   highlight_normal_menu: 'DotfilesPumNormal',
	    \   highlight_selected: 'DotfilesPumSelected',
	    \ })
endif

call ddc#custom#patch_global('sources', ['lsp', 'file', 'buffer', "rg", 'vsnip'])

call ddc#custom#patch_global('sourceOptions', {
	    \	'_': {
	    \     'matchers': ['matcher_fuzzy'],
	    \     'sorters': ['sorter_fuzzy'],
	    \     'converters': ['converter_fuzzy']
	    \	},
	    \	'around': {
	    \	    'mark': 'aro',
	    \	},
	    \	'buffer': {
	    \	    'mark': 'buf',
	    \	},
	    \	'lsp': {
	    \	    'isVolatile': v:true,
	    \	    'mark': 'lsp',
	    \	    'forceCompletionPattern': '\.\w*|:\w*|->\w*',
	    \	},
	    \	'vsnip': {
	    \	    'mark': 'snipet',
	    \	    'dup': 'keep',
	    \	},
	    \	'cmdline': {
	    \	    'mark': 'cmd',
	    \	    "minAutoCompleteLength": 1
	    \	},
	    \	'cmdline_history': {
	    \	    'mark': 'cmdhis',
	    \	    "minAutoCompleteLength": 1,
	    \	    "maxItems": 1000
	    \	},
	    \	'file': {
	    \	    'mark': '',
	    \	    'isVolatile': v:true,
	    \       'forceCompletionPattern': '\S*/\S*|\.\.?',
	    \	},
	    \	'input': {
	    \	    'mark': 'input',
	    \	    'isVolatile': v:true
	    \	},
	    \	'line': {
	    \	    'mark': 'line'
	    \	},
	    \   "rg": {
	    \     "mark": 'rg',
	    \     "minAutoCompleteLength": 4,
	    \   },
	    \ })

call ddc#custom#patch_global('sourceParams', {
	    \   'lsp': {
	    \	    'lspEngine': 'nvim-lsp',
	    \	    'snippetEngine': denops#callback#register({
	    \		    body -> vsnip#anonymous(body)
	    \		}),
	    \	    'enableAdditionalTextEdit': v:true,
	    \	    'enableDisplayDetail': v:true,
	    \   },
	    \	'file': {
	    \	    'filenameChars': "[:keyword:]@"
	    \	}
	    \ })

call ddc#custom#patch_global('filterParams', {
	    \   'converter_fuzzy': {
	    \     'hlGroup': 'SpellBad'
	    \   }
	    \ })

call ddc#custom#patch_filetype(['ps1', 'dosbatch', 'autohotkey', 'registry'], {
	    \	'sourceOptions': {
	    \	  'file': {
	    \	    'forceCompletionPattern': '\S\\\S*',
	    \	  },
	    \	},
	    \	'sourceParams': {
	    \	  'file': {
	    \	    'mode': 'win32',
	    \	  },
	    \	}
	    \ })

" Command line completion
set wildoptions+=fuzzy
call ddc#custom#patch_global('cmdlineSources', {
	    \ ':': ["file", 'cmdline_history', 'cmdline', 'around'],
	    \ '@': ['cmdline_history', 'input', 'file', 'around'],
	    \ '>': ['cmdline_history', 'input', 'file', 'around'],
	    \ '/': ['around', 'line'],
	    \ '?': ['around', 'line'],
	    \ '-': ['around', 'line'],
	    \ '=': ['input'],
	    \ })

nnoremap :  <Cmd>call CommandlinePre()<CR>:

function! CommandlinePre() abort
    cnoremap <Tab>	<Cmd>call pum#map#insert_relative(+1)<CR>
    cnoremap <C-n>   	<Cmd>call pum#map#insert_relative(+1)<CR>
    cnoremap <C-j>   	<Cmd>call pum#map#insert_relative(+1)<CR>
    cnoremap <S-Tab>	<Cmd>call pum#map#insert_relative(-1)<CR>
    cnoremap <C-p>   	<Cmd>call pum#map#insert_relative(-1)<CR>
    cnoremap <C-k>   	<Cmd>call pum#map#insert_relative(-1)<CR>
    cnoremap <C-f>   	<Cmd>call pum#map#insert_relative_page(+1)<CR>
    cnoremap <C-b>   	<Cmd>call pum#map#insert_relative_page(-1)<CR>
    cnoremap <C-y>   	<Cmd>call pum#map#confirm()<CR>
    cnoremap <C-e>   	<Cmd>call pum#map#cancel()<CR>
    cnoremap <C-o>   	<cmd>call ddc#map#manual_complete({
	\   "cmdlineSources": {
	\	':': ["cmdline_history"]
	\   }
	\})<CR>

    autocmd User DDCCmdlineLeave ++once call CommandlinePost()

    " Enable command line completion for the buffer
    call ddc#enable_cmdline_completion()
endfunction

function! CommandlinePost() abort
    silent! cunmap <Tab>
    silent! cunmap <C-n>
    silent! cunmap <C-j>
    silent! cunmap <S-Tab>
    silent! cunmap <C-p>
    silent! cunmap <C-k>
    silent! cunmap <C-y>
    silent! cunmap <C-e>
    silent! cunmap <C-o>
endfunction

call ddc#custom#patch_filetype('ddu-ff', 'ui', 'none') 
call ddc#custom#patch_filetype('ddu-filer', 'ui', 'none') 

call ddc#enable()

inoremap <C-l>	<cmd>call ddc#map#manual_complete()<CR>
inoremap <C-n>	<Cmd>call pum#map#insert_relative(+1)<CR>
inoremap <C-j>	<Cmd>call pum#map#insert_relative(+1)<CR>
inoremap <C-p>	<Cmd>call pum#map#insert_relative(-1)<CR>
inoremap <C-k>	<Cmd>call pum#map#insert_relative(-1)<CR>
inoremap <C-f>  <Cmd>call pum#map#insert_relative_page(+1)<CR>
inoremap <C-b>  <Cmd>call pum#map#insert_relative_page(-1)<CR>
inoremap <C-y>	<Cmd>call pum#map#confirm()<CR>
inoremap <C-e>	<Cmd>call pum#map#cancel()<CR>

" }}}
