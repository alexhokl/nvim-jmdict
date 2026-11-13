-- Tests for verb deinflection support.
-- Covers:
--   * deinflect() unit tests (pure function, no index needed)
--   * find_entries() integration: conjugated form → dictionary entry

local t = require("test.testutil")
local n = require("test.functional.testnvim")()

local function deinflect(word)
  return n.exec_lua(function(w)
    return require("nvim-jmdict")._internal.deinflect(w)
  end, word)
end

-- Defines one test per { word, dictionary form, label? } case, asserting that
-- the dictionary form is among the deinflect candidates of the word.
local function candidate_cases(cases)
  for _, case in ipairs(cases) do
    local word, dict, label = case[1], case[2], case[3]
    local name = word .. " → " .. dict .. (label and " (" .. label .. ")" or "")
    t.it(name, function()
      local candidates = deinflect(word)
      t.ok(vim.tbl_contains(candidates, dict), dict, vim.inspect(candidates))
    end)
  end
end

local function setup()
  n.clear()
  n.exec_lua(function()
    vim.opt.runtimepath:append(vim.fn.getcwd())
  end)
end

-- ---------------------------------------------------------------------------
-- deinflect() unit tests
-- ---------------------------------------------------------------------------

t.describe("deinflect", function()
  t.before_each(setup)

  t.describe("Ichidan (る-verb) forms", function()
    candidate_cases({
      { "食べた", "食べる", "past" },
      { "食べて", "食べる", "te-form" },
      { "食べない", "食べる", "negative" },
      { "食べます", "食べる", "polite" },
      { "食べました", "食べる", "polite past" },
      { "食べません", "食べる", "polite negative" },
      { "食べなかった", "食べる", "negative past" },
      { "食べられる", "食べる", "passive/potential" },
      { "食べさせる", "食べる", "causative" },
      { "食べさせられる", "食べる", "causative-passive" },
      { "食べれば", "食べる", "conditional" },
      { "食べよう", "食べる", "volitional" },
      { "食べている", "食べる", "te-iru progressive" },
    })
  end)

  t.describe("Godan (う-verb) forms", function()
    candidate_cases({
      -- く column
      { "書いた", "書く", "く past" },
      { "書いて", "書く", "く te-form" },
      { "書かない", "書く", "く negative" },
      { "書きます", "書く", "く polite" },
      { "書ける", "書く", "く potential" },
      { "書こう", "書く", "く volitional" },
      -- む column
      { "飲んだ", "飲む", "む past" },
      { "飲んで", "飲む", "む te-form" },
      { "飲まない", "飲む", "む negative" },
      { "飲みます", "飲む", "む polite" },
      -- す column
      { "話した", "話す", "す past" },
      { "話して", "話す", "す te-form" },
      { "話します", "話す", "す polite" },
      { "話せる", "話す", "す potential" },
      -- る column (Godan る)
      { "走った", "走る", "る Godan past" },
      { "走って", "走る", "る Godan te-form" },
      { "走ります", "走る", "る Godan polite" },
      -- う column
      { "言った", "言う", "う past" },
      { "言わない", "言う", "う negative" },
      { "言います", "言う", "う polite" },
      -- Regression: the す progressive rule used to be "していている"
      { "話している", "話す", "す progressive" },
      { "話していた", "話す", "す progressive past" },
    })
  end)

  -- Derived stems conjugated further
  t.describe("chained forms", function()
    candidate_cases({
      -- potential
      { "書けました", "書く" },
      { "書けます", "書く" },
      { "書けた", "書く" },
      { "書けない", "書く" },
      -- passive
      { "書かれました", "書く" },
      { "書かれた", "書く" },
      -- causative
      { "書かせました", "書く" },
      { "書かせた", "書く" },
      -- causative-passive
      { "書かせられる", "書く" },
      { "書かされる", "書く" },
      { "書かせれる", "書く" },
      { "書かせられました", "書く" },
      { "飲まされた", "飲む" },
      { "食べさせられました", "食べる" },
      { "食べさせれる", "食べる" },
    })
  end)

  t.describe("Irregular verb forms (する / くる)", function()
    candidate_cases({
      { "した", "する" },
      { "して", "する" },
      { "しない", "する" },
      { "します", "する" },
      { "しました", "する" },
      { "きた", "くる" },
      { "きて", "くる" },
      { "こない", "くる" },
      { "きます", "くる" },
    })
  end)

  t.describe("Compound する verbs", function()
    candidate_cases({
      { "勉強した", "勉強する" },
      { "勉強して", "勉強する" },
      { "勉強しない", "勉強する" },
      { "勉強します", "勉強する" },
    })
  end)

  t.describe("edge cases", function()
    t.it("returns empty list for empty string", function()
      t.eq(0, #deinflect(""))
    end)

    t.it("does not return the original word as a candidate", function()
      -- 食べる is already a dictionary form; deinflect should not echo it.
      local candidates = deinflect("食べる")
      t.ok(not vim.tbl_contains(candidates, "食べる"), "no 食べる", vim.inspect(candidates))
    end)

    t.it("returns no duplicates", function()
      local seen = {}
      for _, v in ipairs(deinflect("食べた")) do
        t.eq(nil, seen[v], "duplicate candidate: " .. v)
        seen[v] = true
      end
    end)
  end)
end)

-- ---------------------------------------------------------------------------
-- find_entries integration: conjugated form → dictionary entry
-- ---------------------------------------------------------------------------

t.describe("find_entries with deinflection", function()
  local idx = {
    entries = {
      { h = "食べる（たべる）", pos = "v1", g = { "to eat" } },
      { h = "書く（かく）", pos = "v5k", g = { "to write" } },
      { h = "勉強（べんきょう）", pos = "n, vs", g = { "study" } },
      { h = "する", pos = "vs-i", g = { "to do" } },
      { h = "話す（はなす）", pos = "v5s", g = { "to talk" } },
      { h = "飲む（のむ）", pos = "v5m", g = { "to drink" } },
      { h = "飲める（のめる）", pos = "v1", g = { "to be able to drink" } },
    },
    keys = {
      ["食べる"] = { 1 }, ["書く"] = { 2 }, ["勉強する"] = { 3 }, ["する"] = { 4 },
      ["話す"] = { 5 }, ["飲む"] = { 6 }, ["飲める"] = { 7 },
    },
  }

  -- Headwords of the entries find_entries returns for `word`, or nil.
  local function find_heads(word)
    return n.exec_lua(function(i, w)
      local entries = require("nvim-jmdict")._internal.find_entries(i, w)
      return entries and vim.tbl_map(function(e) return e.h end, entries)
    end, idx, word)
  end

  t.before_each(setup)

  t.it("resolves Ichidan past 食べた", function()
    t.eq({ "食べる（たべる）" }, find_heads("食べた"))
  end)

  t.it("resolves Godan polite 書きます", function()
    t.eq({ "書く（かく）" }, find_heads("書きます"))
  end)

  t.it("resolves compound する verb 勉強した", function()
    t.eq({ "勉強（べんきょう）" }, find_heads("勉強した"))
  end)

  t.it("resolves bare した to する", function()
    t.eq({ "する" }, find_heads("した"))
  end)

  t.it("resolves Godan す progressive 話している", function()
    t.eq({ "話す（はなす）" }, find_heads("話している"))
  end)

  t.it("resolves chained potential polite past 書けました", function()
    t.eq({ "書く（かく）" }, find_heads("書けました"))
  end)

  t.it("resolves colloquial causative-passive 書かせれる", function()
    t.eq({ "書く（かく）" }, find_heads("書かせれる"))
  end)

  t.it("uses only the shallowest deinflection depth that matches", function()
    -- 飲めました → 飲める (depth 1) → 飲む (depth 2); 飲む must not be added.
    t.eq({ "飲める（のめる）" }, find_heads("飲めました"))
  end)

  t.it("returns nil when nothing deinflects to a known word", function()
    t.eq(nil, find_heads("zzz全然不明zzz"))
  end)
end)
