local M = {}
local titles, generations = {}, {}
local title_changed

function M.root(path)
    local root = vim.env.TYPST_ROOT
    if root and vim.fs.relpath(root, path) then
        return root
    end
    return vim.fs.root(path, '.git') or vim.fs.dirname(path)
end

function M.typst_args(path)
    local root = M.root(path)
    local args = {}
    for _, name in ipairs({ 'TypstKSlide', 'TypstKSreport' }) do
        local fonts = vim.fs.joinpath(root, 'vendor', name, 'fonts')
        if vim.fn.isdirectory(fonts) == 1 then
            vim.list_extend(args, { '--font-path', fonts })
        end
    end
    if #args > 0 then
        table.insert(args, '--ignore-system-fonts')
    end
    if vim.fn.filereadable(vim.fs.joinpath(root, 'slides', 'plot-preview.typ')) == 1 then
        table.insert(args, '--input=study-preview=true')
    end
    return args
end

function M.name(path)
    if path == '' then return '[No Name]' end
    if titles[path] then return titles[path] end
    if vim.fs.basename(path) == 'main.typ' then
        return vim.fs.basename(vim.fs.dirname(path))
    end
    if vim.endswith(path, '.typ') then
        return vim.fn.fnamemodify(path, ':t:r')
    end
    return vim.fn.pathshorten(vim.fn.fnamemodify(path, ':~:.'))
end

-- Typst serializes rich metadata such as [#super[229]ThF] as content nodes.
local function plain(value)
    if type(value) == 'string' then return value end
    if type(value) ~= 'table' then return '' end
    if value.func == 'space' or value.func == 'linebreak' then return ' ' end
    if value.children then return table.concat(vim.tbl_map(plain, value.children)) end
    return plain(value.text or value.body)
end

function M.refresh(path)
    if not vim.endswith(path, '.typ') or vim.fn.filereadable(path) ~= 1
        or vim.fn.executable('typst') ~= 1 then return end
    local generation = (generations[path] or 0) + 1
    generations[path] = generation
    local args = { 'typst', 'query', '--root', M.root(path), '--field', 'value' }
    vim.list_extend(args, M.typst_args(path))
    vim.list_extend(args, { path, '<typst-tab-title>' })
    vim.system(args, { text = true, timeout = 20000 }, vim.schedule_wrap(function(result)
        if result.code ~= 0 or generations[path] ~= generation then return end
        local ok, values = pcall(vim.json.decode, result.stdout)
        if not ok or type(values) ~= 'table' then return end
        local title = vim.trim(plain(values[1]):gsub('%s+', ' '))
        local before = M.name(path)
        titles[path] = title ~= '' and title or nil
        local after = M.name(path)
        if after ~= before then
            vim.cmd.redrawtabline()
            if title_changed then title_changed(path, after) end
        end
    end))
end

function M.on_change(callback)
    title_changed = callback
end

function M.tabline()
    local parts = {}
    local current = vim.api.nvim_get_current_tabpage()
    for index, tab in ipairs(vim.api.nvim_list_tabpages()) do
        local buffer = vim.api.nvim_win_get_buf(vim.api.nvim_tabpage_get_win(tab))
        local name = M.name(vim.api.nvim_buf_get_name(buffer)):gsub('%%', '%%%%')
        local windows = vim.api.nvim_tabpage_list_wins(tab)
        local count = #windows > 1 and tostring(#windows) .. ' ' or ''
        local modified = ''
        for _, window in ipairs(windows) do
            if vim.bo[vim.api.nvim_win_get_buf(window)].modified then
                modified = '+ '
                break
            end
        end
        local highlight = tab == current and 'TabLineSel' or 'TabLine'
        parts[#parts + 1] = ('%%#%s#%%%dT %s%s%s '):format(highlight, index, count, modified, name)
    end
    local close = #parts > 1 and '%=%#TabLine#%999X X %X' or ''
    return table.concat(parts) .. '%T%#TabLineFill#' .. close
end

function M.setup()
    if vim.o.tabline == '' then
        _G.dotfiles_typst_tabline = M.tabline
        vim.o.tabline = '%!v:lua.dotfiles_typst_tabline()'
    end
    local group = vim.api.nvim_create_augroup('DotfilesTypstTabTitles', { clear = true })
    vim.api.nvim_create_autocmd({ 'BufReadPost', 'BufWritePost' }, {
        group = group,
        pattern = '*.typ',
        callback = function(event)
            M.refresh(vim.api.nvim_buf_get_name(event.buf))
        end,
    })
    for _, buffer in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_is_loaded(buffer) then
            M.refresh(vim.api.nvim_buf_get_name(buffer))
        end
    end
end

return M
