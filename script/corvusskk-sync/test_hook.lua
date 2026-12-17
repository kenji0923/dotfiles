local directory, hook = arg[1], arg[2]
local header = "# CorvusSKK WordSync 2\n"
local function write(name,text)
    local file=assert(io.open(directory.."/"..name,"wb"))
    assert(file:write(text)); assert(file:close())
end
local function hex(text)
    return (text:gsub(".",function(c) return string.format("%02x",c:byte()) end))
end
local function deletion(id,key,word)
    return "D\t"..id.."\t"..hex(key).."\t"..hex(word).."\t1\n"
end
local user,base = {}, {reading="word;annotation",symbol='(concat "a\\057b\\073c");note'}
local additions=0
local function start()
    function lua_skk_search(key,okuri)
        local word=user[key] or base[key]
        return word and "/"..word.."/\n" or ""
    end
    function lua_skk_add(ari,key,word,annotation,okuri)
        additions=additions+1; user[key]=word
    end
    function lua_skk_delete(ari,key,word) user[key]=nil end
    function lua_skk_complement(key) return "/reading/\n" end
    function lua_skk_reverse(word) return "reading" end
    CORVUS_SYNC_DIRECTORY=directory; CORVUS_SYNC_DEVICE="test"
    dofile(hook)
end
write("effective-operations.tsv",header)
start()
assert(lua_skk_search("reading",""):find("word",1,true))
lua_skk_add(false,"reading","word","","")
assert(additions==1)
-- No difference: candidate learning creates no operation.
assert(io.open(directory.."/deletions.log","rb")==nil)
lua_skk_delete(false,"reading","word")
-- A stale selection from the old menu must not restore the deletion.
lua_skk_add(false,"reading","word","","")
assert(additions==1)
assert(lua_skk_search("reading","")=="")
assert(lua_skk_complement("r")=="")
assert(lua_skk_reverse("word")=="")
-- Normal registration after the empty lookup restores it immediately.
lua_skk_add(false,"reading","word","","")
assert(additions==2)
assert(lua_skk_search("reading",""):find("word",1,true))
-- Restart preserves a deletion and restoration even before periodic sync.
start()
assert(lua_skk_search("reading",""):find("word",1,true))
-- Incoming deletion while a menu is open must not become a restoration.
write("effective-operations.tsv",header..deletion("remote-1","reading","word"))
lua_skk_add(false,"reading","word","","")
assert(additions==2)
assert(lua_skk_search("reading","")=="")
-- A second unseen delete after lookup also prevents a stale restoration.
write("effective-operations.tsv",header..deletion("remote-1","reading","word")..deletion("remote-2","reading","word"))
lua_skk_add(false,"reading","word","","")
assert(additions==2)
assert(lua_skk_search("reading","")=="")
lua_skk_add(false,"reading","word","","")
assert(additions==3)
assert(lua_skk_search("reading",""):find("word",1,true))
-- Delete/reregister within one sync interval is not lost.
lua_skk_delete(false,"reading","word")
assert(lua_skk_search("reading","")=="")
lua_skk_add(false,"reading","word","","")
assert(additions==4)
-- Annotation variants and literal concat escapes share one identity.
write("effective-operations.tsv",header..deletion("remote-symbol","symbol","a/b;c"))
assert(lua_skk_search("symbol","")=="")
-- A fresh process cannot restore a deletion without a post-delete lookup.
write("effective-operations.tsv",header..deletion("remote-3","reading","word"))
start()
lua_skk_add(false,"reading","word","","")
assert(additions==4)
assert(lua_skk_search("reading","")=="")
lua_skk_add(false,"reading","word","","")
assert(additions==5)
print("Lua callback scenarios passed")
