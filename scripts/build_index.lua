-- Builds the nvim-jmdict lookup index in a separate process, so the editor
-- stays responsive while the 56 MB dictionary is decoded.
--
-- Usage: nvim --clean -l scripts/build_index.lua <dictionary.json> <cache.json>
-- Exits 0 on success; on failure prints error lines to stderr and exits 1.
local root = vim.fs.dirname(vim.fs.dirname(vim.fs.abspath(arg[0])))
package.path = root .. "/lua/?.lua;" .. package.path

local build = require("nvim-jmdict.build")

local function fail(lines)
  io.stderr:write(table.concat(lines, "\n") .. "\n")
  os.exit(1)
end

if not arg[1] or not arg[2] then
  fail({ "usage: nvim --clean -l scripts/build_index.lua <dictionary.json> <cache.json>" })
end

local idx, err = build.build(arg[1])
if not idx then fail(err) end

local ok, write_err = build.serialize(idx, arg[2])
if not ok then fail({ "Could not write cache " .. arg[2] .. ": " .. write_err }) end
