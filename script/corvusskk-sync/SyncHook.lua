-- Loaded after the user's original CorvusSKK init.lua.
-- Record membership changes, not candidate ordering. Never use wall-clock order.
local directory = assert(CORVUS_SYNC_DIRECTORY)
local device = assert(CORVUS_SYNC_DEVICE)
local journal = directory .. "/deletions.log"
local state_path = directory .. "/effective-operations.tsv"
local header = "# CorvusSKK WordSync 2\n"
local original_search = assert(lua_skk_search)
local original_add = assert(lua_skk_add)
local original_delete = assert(lua_skk_delete)
local original_complement = assert(lua_skk_complement)
local original_reverse = assert(lua_skk_reverse)
local cached_state, cached_journal = nil, ""
local blocked, sequence, searches = {}, 0, {}

local function hex(value)
    return (value:gsub(".", function(char) return string.format("%02x", string.byte(char)) end))
end

local function canonical(value)
    local body = value:match('^%(%s*concat%s+"(.*)"%s*%)$')
    if not body then return value end
    body = body:gsub('"%s+"', '')
    local result, index = {}, 1
    while index <= #body do
        local char = body:sub(index, index)
        if char ~= "\\" then
            result[#result+1] = char
            index = index + 1
        else
            index = index + 1
            if index > #body then break end
            local octal = body:sub(index, index+2)
            if octal:match("^[0-3][0-7][0-7]$") then
                local number = tonumber(octal, 8)
                if number >= 32 and number <= 126 then result[#result+1] = string.char(number) end
                index = index + 3
            else
                char = body:sub(index, index)
                if char == "s" then result[#result+1] = " "
                elseif not char:find("[abtnvfred ]") then result[#result+1] = char end
                index = index + 1
            end
        end
    end
    return table.concat(result)
end

local function identity(key, candidate)
    return hex(key) .. ":" .. hex(canonical(candidate))
end

local function read_all(path)
    local file = io.open(path, "rb")
    if not file then return nil end
    local data = file:read("*a")
    file:close()
    return data
end

local function remember_sequence(id)
    local prefix = device .. "-"
    if id:sub(1,#prefix) == prefix then
        sequence = math.max(sequence, tonumber(id:sub(#prefix+1),16) or 0)
    end
end

local function refresh()
    local state = read_all(state_path)
    if state and state:sub(1,#header) == header and state:sub(-1) == "\n" then
        cached_state = state
    end
    local local_data = read_all(journal)
    if local_data then cached_journal = local_data end
    local deletes, cleared = {}, {}
    if cached_state then
        for line in cached_state:gmatch("([^\n]+)\n") do
            local id, key, candidate = line:match("^D\t([%w_-]+)\t(%x+)\t(%x+)\t[01]$")
            if id then deletes[id] = key .. ":" .. candidate; remember_sequence(id) end
            id, key, candidate = line:match("^A\t([%w_-]+)\t(%x+)\t(%x+)$")
            if id then cleared[id] = key .. ":" .. candidate end
            id = line:match("^R\t([%w_-]+)$")
            if id then remember_sequence(id) end
        end
    end
    for line in cached_journal:gmatch("([^\n]+)\n") do
        local id, key, candidate = line:match("^D\t([%w_-]+)\t(%x+)\t(%x+)\t[01]\tEND$")
        if id then
            deletes[id] = key .. ":" .. candidate
            remember_sequence(id)
        end
        local clears
        id, key, candidate, clears = line:match("^R\t([%w_-]+)\t(%x+)\t(%x+)\t[01]\t([%w_,%-]+)\tEND$")
        if id then
            for deletion in clears:gmatch("[^,]+") do cleared[deletion] = key .. ":" .. candidate end
            remember_sequence(id)
        end
    end
    blocked = {}
    for id, pair in pairs(deletes) do
        if cleared[id] ~= pair then
            blocked[pair] = blocked[pair] or {}
            blocked[pair][id] = true
        end
    end
    return cached_state ~= nil
end

local function filtered(key, candidates)
    local result, presented = {}, {}
    for token in candidates:gmatch("/([^/\r\n]+)") do
        local candidate = token:match("^([^;]+)") or token
        local pair = identity(key,candidate)
        if not blocked[pair] then
            result[#result+1] = token
            presented[pair] = true
        end
    end
    if #result == 0 then return "", presented end
    return "/" .. table.concat(result,"/") .. "/\n", presented
end

local function append(kind, okuriari, key, candidate, clears)
    sequence = sequence + 1
    local id = device .. "-" .. string.format("%016x",sequence)
    local record = "\n" .. kind .. "\t" .. id .. "\t" .. hex(key) .. "\t" .. hex(canonical(candidate))
        .. "\t" .. (okuriari and "0" or "1")
    if clears then record = record .. "\t" .. table.concat(clears,",") end
    record = record .. "\tEND\n"
    local file = assert(io.open(journal,"ab"), "Cannot open the word operation journal")
    assert(file:write(record))
    assert(file:flush())
    assert(file:close())
    cached_journal = cached_journal .. record
    refresh()
end

function lua_skk_search(key, okuri)
    if not refresh() then return "" end
    local result, presented = filtered(key, original_search(key,okuri))
    local observed = {}
    for pair, ids in pairs(blocked) do
        if pair:sub(1,#hex(key)+1) == hex(key) .. ":" then
            for id in pairs(ids) do observed[id] = true end
        end
    end
    searches[key] = {presented=presented, observed=observed}
    return result
end

function lua_skk_add(okuriari, key, candidate, annotation, okuri)
    if not refresh() then return end
    local pair = identity(key,candidate)
    local ids = blocked[pair]
    if ids then
        -- A registration follows a lookup in which this candidate was absent.
        -- A choice from a menu opened before deletion must not restore it.
        local search = searches[key]
        if not search or search.presented[pair] then return end
        local clears = {}
        for id in pairs(ids) do
            if not search.observed[id] then return end
            clears[#clears+1] = id
        end
        table.sort(clears)
        append("R",okuriari,key,candidate,clears)
    end
    original_add(okuriari,key,candidate,annotation,okuri)
end

function lua_skk_delete(okuriari, key, candidate)
    assert(refresh(), "The word synchronization state is unavailable")
    append("D",okuriari,key,candidate)
    original_delete(okuriari,key,candidate)
end

function lua_skk_complement(key)
    if not refresh() then return "" end
    local candidates = original_complement(key)
    if not next(blocked) then return candidates end
    local result = {}
    for token in candidates:gmatch("/([^/\r\n]+)") do
        local reading = canonical(token)
        if filtered(reading,original_search(reading,"")) ~= "" then result[#result+1] = token end
    end
    if #result == 0 then return "" end
    return "/" .. table.concat(result,"/") .. "/\n"
end

function lua_skk_reverse(candidate)
    if not refresh() then return "" end
    local key = original_reverse(candidate)
    if blocked[identity(key,candidate)] then return "" end
    return key
end

refresh()
