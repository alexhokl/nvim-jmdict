local t = require("test.testutil")
local n = require("test.functional.testnvim")()

local FIXTURE = vim.fn.getcwd() .. "/test/fixtures/jmdict_sample.json"

local function write_file(path, content)
  local f = assert(io.open(path, "wb"))
  f:write(content)
  f:close()
end

-- Set the mtime of a file (seconds since epoch).
local function set_mtime(path, secs)
  assert(vim.uv.fs_utime(path, secs, secs))
end

-- Starts a fresh Nvim with the plugin set up. In the child, `_G.heads(entries)`
-- maps entries to their headwords, and `_G.idx` is the fixture index when
-- `with_index` is set.
local function setup(with_index)
  n.clear()
  n.exec_lua(function(fixture, build)
    vim.opt.runtimepath:append(vim.fn.getcwd())
    local plugin = require("nvim-jmdict")
    plugin.setup()
    _G.heads = function(entries)
      return vim.tbl_map(function(e) return e.h end, entries or {})
    end
    if build then
      _G.idx = plugin._internal.build_index_from_json(fixture)
    end
  end, FIXTURE, with_index or false)
end

t.describe("build_index_from_json", function()
  t.before_each(function()
    setup(true)
  end)

  t.it("indexes kanji forms and kana readings", function()
    local keys = n.exec_lua(function()
      return _G.idx.keys
    end)
    t.eq(keys["研究"], keys["けんきゅう"])
    t.eq(keys["食べる"], keys["喰べる"])
    t.eq(keys["今日"], keys["こんにち"])
  end)

  t.it("keeps entries sharing a reading in dictionary order", function()
    t.eq({ "紙（かみ）", "神（かみ）" }, n.exec_lua(function()
      local entries = vim.tbl_map(function(i) return _G.idx.entries[i] end, _G.idx.keys["かみ"])
      return _G.heads(entries)
    end))
  end)

  t.it("builds headword, first-sense part of speech and English glosses", function()
    t.eq({
      h = "研究（けんきゅう）",
      pos = "n, vs",
      g = { "study", "research", "investigation" },
    }, n.exec_lua(function()
      return _G.idx.entries[_G.idx.keys["研究"][1]]
    end))
  end)

  t.it("uses the kana alone as headword for kana-only entries", function()
    t.eq("ゝ", n.exec_lua(function()
      return _G.idx.entries[_G.idx.keys["ゝ"][1]].h
    end))
  end)

  t.it("skips entries without English glosses", function()
    t.eq(nil, n.exec_lua(function()
      return _G.idx.keys["無英語"]
    end))
  end)

  t.it("returns nil when file is missing", function()
    t.eq(nil, n.exec_lua(function()
      return require("nvim-jmdict")._internal.build_index_from_json("/nonexistent/jmdict.json")
    end))
  end)

  t.it("returns nil on malformed JSON", function()
    local path = vim.fn.tempname()
    write_file(path, "[{not json")
    local idx = n.exec_lua(function(p)
      return require("nvim-jmdict")._internal.build_index_from_json(p)
    end, path)
    os.remove(path)
    t.eq(nil, idx)
  end)
end)

t.describe("index cache", function()
  local cache_path

  -- Loads the index from FIXTURE through the cache at `cache_path`, in a
  -- vim.async task (building it in a headless Nvim if needed).
  local function load_index()
    return n.exec_lua(function()
      return vim.async.run(require("nvim-jmdict")._internal.load_index):wait(10000)
    end)
  end

  -- Wraps vim.system in the child to record the commands it runs.
  local function record_system()
    n.exec_lua(function()
      _G.spawned = {}
      local system = vim.system
      vim.system = function(cmd, ...)
        table.insert(_G.spawned, cmd)
        return system(cmd, ...)
      end
    end)
  end

  local function load_cached_index(dict)
    return n.exec_lua(function(cache, source)
      return require("nvim-jmdict")._internal.load_cached_index(cache, source)
    end, cache_path, dict)
  end

  t.before_each(function()
    setup()
    cache_path = vim.fn.tempname() .. "/index.json"
    n.exec_lua(function(dict, cache)
      local plugin = require("nvim-jmdict")
      plugin.options.dictionary_path = dict
      plugin.options.cache_path = cache
    end, FIXTURE, cache_path)
  end)

  t.after_each(function()
    os.remove(cache_path)
  end)

  t.it("writes the cache on first load and reads it back", function()
    local built = load_index()
    t.ok(vim.uv.fs_stat(cache_path) ~= nil, "cache file", "none")
    t.eq(built, load_cached_index(FIXTURE))
  end)

  t.it("ignores a cache older than the dictionary", function()
    load_index()
    local now = os.time()
    set_mtime(cache_path, now - 100)
    local dict = vim.fn.tempname()
    assert(vim.uv.fs_copyfile(FIXTURE, dict))
    set_mtime(dict, now)
    local cached = load_cached_index(dict)
    os.remove(dict)
    t.eq(nil, cached)
  end)

  t.it("ignores a corrupt cache", function()
    load_index()
    write_file(cache_path, "garbage")
    set_mtime(cache_path, os.time() + 100)
    t.eq(nil, load_cached_index(FIXTURE))
  end)

  t.it("builds the cache in a headless Nvim running scripts/build_index.lua", function()
    record_system()
    local built = load_index()
    local spawned = n.exec_lua(function() return _G.spawned end)
    t.eq(1, #spawned)
    t.eq({ "--clean", "-l" }, { spawned[1][2], spawned[1][3] })
    t.matches("/scripts/build_index%.lua$", spawned[1][4])
    t.eq({ FIXTURE, cache_path }, { spawned[1][5], spawned[1][6] })
    t.eq(built, load_cached_index(FIXTURE))
  end)

  t.it("does not rebuild when the cache is fresh", function()
    load_index()
    n.exec_lua(function() require("nvim-jmdict")._index = nil end)
    record_system()
    load_index()
    t.eq(0, n.exec_lua(function() return #_G.spawned end))
  end)

  t.it("shares one build between concurrent loads", function()
    record_system()
    local r = n.exec_lua(function()
      local load = require("nvim-jmdict")._internal.load_index
      local a, b = vim.async.run(load), vim.async.run(load)
      local ia, ib = a:wait(10000), b:wait(10000)
      return { spawned = #_G.spawned, same = ia == ib, entries = #ia.entries }
    end)
    t.eq(1, r.spawned)
    t.eq(true, r.same)
    t.ok(r.entries > 0)
  end)

  t.it("inserts the chosen entry after building the index on first use", function()
    n.api.nvim_buf_set_lines(0, 0, -1, false, { "研究" })
    n.api.nvim_win_set_cursor(0, { 1, 0 })
    n.exec_lua(function()
      vim.ui.select = function(items, _, on_choice) on_choice(items[1]) end
      require("nvim-jmdict")._internal.lookup_and_write_after_current_word():wait(10000)
    end)
    t.eq({ "研究 (study; research; investigation)" }, n.api.nvim_buf_get_lines(0, 0, -1, false))
  end)

  t.it("reports a failed build and returns nil", function()
    local dict = vim.fn.tempname()
    write_file(dict, "[{not json")
    local r = n.exec_lua(function(d)
      require("nvim-jmdict").options.dictionary_path = d
      local idx = vim.async.run(require("nvim-jmdict")._internal.load_index):wait(10000)
      return { idx = idx, messages = vim.fn.execute("messages") }
    end, dict)
    os.remove(dict)
    t.eq(nil, r.idx)
    t.matches("Failed to parse " .. vim.pesc(dict), r.messages)
  end)

  t.it("reports a missing dictionary without starting a build", function()
    record_system()
    local r = n.exec_lua(function()
      require("nvim-jmdict").options.dictionary_path = "/no/such/jmdict.json"
      local idx = vim.async.run(require("nvim-jmdict")._internal.load_index):wait(10000)
      return { idx = idx, spawned = #_G.spawned, messages = vim.fn.execute("messages") }
    end)
    t.eq(nil, r.idx)
    t.eq(0, r.spawned)
    t.matches("Dictionary not found at /no/such/jmdict.json", r.messages)
  end)
end)

t.describe("lookup", function()
  -- Headwords of the entries find_entries returns for `word`.
  local function find_heads(word)
    return n.exec_lua(function(w)
      return _G.heads(require("nvim-jmdict")._internal.find_entries(_G.idx, w))
    end, word)
  end

  -- find_longest_prefix(idx, ...) as { heads = headwords or nil, len = match length }.
  local function longest_prefix(text, start, max_chars)
    return n.exec_lua(function(...)
      local entries, len = require("nvim-jmdict")._internal.find_longest_prefix(_G.idx, ...)
      return { heads = entries and _G.heads(entries), len = len }
    end, text, start, max_chars)
  end

  t.before_each(function()
    setup(true)
  end)

  t.it("find_entries matches kanji and kana exactly", function()
    t.eq({ "研究（けんきゅう）" }, find_heads("研究"))
    t.eq({ "研究（けんきゅう）" }, find_heads("けんきゅう"))
  end)

  t.it("find_longest_prefix prefers the longest match", function()
    t.eq({ heads = { "研究者（けんきゅうしゃ）" }, len = #"研究者" },
      longest_prefix("研究者が来た", 1, 12))
  end)

  t.it("find_longest_prefix deinflects before falling back to shorter prefixes", function()
    t.eq({ heads = { "食べる（たべる）" }, len = #"食べた" },
      longest_prefix("食べたい", 1, 12))
  end)

  t.it("find_longest_prefix starts at the given byte offset", function()
    t.eq({ heads = { "来る（くる）" }, len = #"来た" },
      longest_prefix("研究者が来た", #"研究者が" + 1, 12))
  end)

  t.it("find_longest_prefix respects max_prefix_length", function()
    t.eq({ "研究（けんきゅう）" }, longest_prefix("研究者", 1, 2).heads)
  end)

  t.it("find_longest_prefix returns nil when nothing matches", function()
    t.eq({ heads = nil, len = 0 }, longest_prefix("zzz", 1, 12))
  end)
end)

t.describe("formatting", function()
  local entry = { h = "研究（けんきゅう）", pos = "n, vs", g = { "study", "research" } }

  t.before_each(function()
    setup()
  end)

  t.it("formats picker rows", function()
    t.eq("研究（けんきゅう） [n, vs] study; research", n.exec_lua(function(e)
      return require("nvim-jmdict")._internal.format_item(e)
    end, entry))
  end)

  t.it("omits empty part of speech", function()
    t.eq("ゝ x", n.exec_lua(function()
      return require("nvim-jmdict")._internal.format_item({ h = "ゝ", pos = "", g = { "x" } })
    end))
  end)

  t.it("formats inserted text with configurable format and separator", function()
    t.eq({ " (study; research)", "[study, research]" }, n.exec_lua(function(e)
      local plugin = require("nvim-jmdict")
      local default = plugin._internal.format_insertion(e)
      plugin.options.insert_format = "[%s]"
      plugin.options.gloss_separator = ", "
      return { default, plugin._internal.format_insertion(e) }
    end, entry))
  end)
end)

t.describe("buffer insertion", function()
  -- Puts `lines` in the current buffer, moves the cursor to byte `col` of the
  -- first line and runs `handler` ("current_word" or "visual_selection") with
  -- a vim.ui.select stub that picks item `choice` (cancels when nil).
  -- `visual_keys`, if given, are run with :normal! first to make a selection.
  -- Returns the picker's headwords (nil when it did not open) and the notify
  -- messages.
  local function lookup(lines, col, handler, choice, visual_keys)
    n.api.nvim_buf_set_lines(0, 0, -1, false, lines)
    n.api.nvim_win_set_cursor(0, { 1, col })
    return n.exec_lua(function(h, c, keys)
      local internal = require("nvim-jmdict")._internal
      local result = { messages = {} }
      internal.set_notify(function(msg) table.insert(result.messages, msg) end)
      vim.ui.select = function(items, _, on_choice)
        result.items = _G.heads(items)
        on_choice(c and items[c] or nil, c)
      end
      if keys then vim.cmd("normal! " .. keys) end
      -- The handler returns its vim.async task once the picker would open.
      local task = internal["lookup_and_write_after_" .. h]()
      if task then task:wait(1000) end
      return result
    end, handler, choice or false, visual_keys or false)
  end

  local function buf_lines()
    return n.api.nvim_buf_get_lines(0, 0, -1, false)
  end

  t.before_each(function()
    setup(true)
    n.exec_lua(function()
      require("nvim-jmdict")._index = _G.idx
    end)
  end)

  t.it("normal mode inserts after the longest match from the cursor", function()
    local result = lookup({ "研究者が来た" }, 0, "current_word", 1)
    t.eq(1, #result.items)
    t.eq({ "研究者 (researcher)が来た" }, buf_lines())
  end)

  t.it("normal mode inserts after conjugated text mid-line", function()
    lookup({ "研究者が来た。" }, #"研究者が", "current_word", 1)
    t.eq({ "研究者が来た (to come)。" }, buf_lines())
  end)

  t.it("always shows the picker and lists every matching entry", function()
    local result = lookup({ "かみ" }, 0, "current_word", 2)
    t.eq({ "紙（かみ）", "神（かみ）" }, result.items)
    t.eq({ "かみ (god; deity)" }, buf_lines())
  end)

  t.it("leaves the buffer untouched when the picker is cancelled", function()
    lookup({ "研究" }, 0, "current_word", nil)
    t.eq({ "研究" }, buf_lines())
  end)

  t.it("notifies without opening the picker when nothing matches", function()
    local result = lookup({ "zzz" }, 0, "current_word", 1)
    t.eq(nil, result.items)
    t.eq(1, #result.messages)
  end)

  t.it("visual mode inserts after the selection", function()
    lookup({ "今日食べた物" }, #"今日", "visual_selection", 1, "v2l")
    t.eq({ "今日食べた (to eat)物" }, buf_lines())
  end)
end)
