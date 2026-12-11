-- lua spec/vocab/vocab_deletions_test.lua
-- Word deletions: tombstones for words this device synced before but no longer has, and the server merge.
package.path = './syncest.koplugin/?.lua;' .. package.path
local dir = os.tmpname(); os.remove(dir); os.execute('mkdir -p ' .. dir)
local stub = function(t) return function() return t end end
package.preload['datastorage'] = stub({ getSettingsDir = function() return dir end })
package.preload['logger'] = stub({ dbg = function() end, info = function() end, warn = function() end })
package.preload['syncest_i18n'] = stub(function(s) return s end)
package.preload['lua-ljsqlite3/init'] = stub({})
package.preload['libs/libkoreader-lfs'] = stub({
    attributes = function(p, k) local f = io.open(p) if f then f:close() return k and 'file' or {} end end,
    symlinkattributes = function() return nil end,
    mkdir = function(p) os.execute('mkdir -p ' .. p) return true end,
    dir = function() return function() return nil end end,
})
-- A tiny JSON for the known-words file: {"words":["a","b"]}.
package.preload['json'] = stub({
    encode = function(t) local q = {} for _, w in ipairs(t.words) do q[#q + 1] = '"' .. w .. '"' end return '{"words":[' .. table.concat(q, ',') .. ']}' end,
    decode = function(s) local t = {} for w in s:gmatch('"([^"]+)"') do if w ~= 'words' then t[#t + 1] = w end end return { words = t } end,
})
package.preload['apps/cloudstorage/webdavapi'] = stub({})
package.preload['socket.http'] = stub({})
package.preload['socketutil'] = stub({})
package.preload['syncest_lib.exts'] = stub({})

local Vocab = require('syncest_syncvocab')
local Client = require('webdav_syncclient')
local function words(...) local t = {} for _, w in ipairs({...}) do t[#t + 1] = { word = w, create_time = 100, review_time = 100 } end return t end
local function find(list, word) for _, w in ipairs(list) do if w.word == word then return w end end end

-- First sync with this version: nothing known yet, so no tombstones.
local out = Vocab:withDeletions(words('a', 'b', 'c'))
assert(#out == 3)
Vocab:saveKnown(words('a', 'b', 'c'))

-- "b" deleted in KOReader: it goes up as a tombstone.
out = Vocab:withDeletions(words('a', 'c'))
assert(#out == 3 and find(out, 'b').deleted and find(out, 'b').deleted_time >= 100)

-- An empty builder sends no tombstones (likely a missing database).
assert(#Vocab:withDeletions({}) == 0)

-- Server merge: the tombstone replaces the older entry...
local server = words('a', 'b', 'c')
local merged = Client._mergeVocab(nil, server, out)
assert(find(merged, 'b').deleted, 'tombstone should win over an older entry')
-- ...an older device pushing the old entry again doesn't bring it back...
merged = Client._mergeVocab(nil, merged, words('b'))
assert(find(merged, 'b').deleted, 'an older entry must not undo a deletion')
-- ...but adding the word again later does.
merged = Client._mergeVocab(nil, merged, { { word = 'b', create_time = os.time() + 10, review_time = os.time() + 10 } })
assert(not find(merged, 'b').deleted, 'a newer entry should win over the tombstone')
-- Plain entries still merge by review count.
merged = Client._mergeVocab(nil, { { word = 'x', review_count = 3, review_time = 1 } }, { { word = 'x', review_count = 1, review_time = 9 } })
assert(find(merged, 'x').review_count == 3)
os.execute('rm -rf ' .. dir)
print('PASS: tombstones for deleted words, none on first sync or empty builder; merge: newer of tombstone and entry wins')
