-- Builds the compact lookup index from a JMdict JSON file. Pure: no options,
-- no notifications, so it runs both in the editor and in the headless worker
-- (scripts/build_index.lua) that builds the index off the main thread.
--
-- The index is { entries = { { h, pos, g = { gloss... } } }, keys = { [text] = { entry_idx... } } }.
-- `h` is the display headword, `pos` the first sense's part-of-speech tags,
-- `g` every English gloss of every sense in order. `keys` maps each kanji form
-- and kana reading to the entries carrying it, in dictionary (id) order.
local M = {}

function M.read_file(path)
  local f, err = io.open(path, "rb")
  if not f then return nil, err end
  local s = f:read("*a")
  f:close()
  return s
end

local function compact_entry(entry)
  local kanji = entry.kanji and entry.kanji[1] and entry.kanji[1].text
  local kana = entry.kana and entry.kana[1] and entry.kana[1].text
  local headword
  if kanji and kana then
    headword = kanji .. "（" .. kana .. "）"
  else
    headword = kanji or kana or ""
  end

  local pos = ""
  local glosses = {}
  for i, sense in ipairs(entry.sense or {}) do
    if i == 1 and type(sense.partOfSpeech) == "table" then
      pos = table.concat(sense.partOfSpeech, ", ")
    end
    for _, gloss in ipairs(sense.gloss or {}) do
      if (gloss.lang == nil or gloss.lang == "eng") and gloss.text then
        glosses[#glosses + 1] = gloss.text
      end
    end
  end
  return { h = headword, pos = pos, g = glosses }
end

-- Returns the index, or nil and a list of error lines.
function M.build(path)
  if not vim.uv.fs_stat(path) then
    return nil, {
      "Dictionary not found at " .. path,
      "Set dictionary_path in setup() to a JMdict JSON file.",
    }
  end

  local content, read_err = M.read_file(path)
  if not content then
    return nil, { "Failed to read " .. path, tostring(read_err) }
  end
  local ok, data = pcall(vim.json.decode, content)
  content = nil
  if not ok or type(data) ~= "table" then
    return nil, { "Failed to parse " .. path, tostring(data) }
  end

  local entries = {}
  local keys = {}
  local function add_key(text, entry_idx)
    if not text or text == "" then return end
    local list = keys[text]
    if not list then
      keys[text] = { entry_idx }
    elseif list[#list] ~= entry_idx then
      list[#list + 1] = entry_idx
    end
  end

  for _, entry in ipairs(data) do
    local compact = compact_entry(entry)
    if #compact.g > 0 then
      entries[#entries + 1] = compact
      local entry_idx = #entries
      for _, k in ipairs(entry.kanji or {}) do add_key(k.text, entry_idx) end
      for _, k in ipairs(entry.kana or {}) do add_key(k.text, entry_idx) end
    end
  end
  return { entries = entries, keys = keys }
end

-- Writes `idx` as JSON to `path` via a temporary file, so a reader never sees
-- a half-written cache. Returns true, or false and an error message.
function M.serialize(idx, path)
  vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
  local tmp = path .. ".tmp"
  local f, err = io.open(tmp, "wb")
  if not f then return false, tostring(err) end
  f:write(vim.json.encode(idx))
  f:close()
  local ok, rename_err = os.rename(tmp, path)
  if not ok then
    pcall(os.remove, tmp)
    return false, tostring(rename_err)
  end
  return true
end

return M
