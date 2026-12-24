-- @cache-inputs TESTS/sheets/ TESTS/any_file/ native/server/
---@diagnostic disable: undefined-global

-- The sheets about Neovim's side of the preview, which run with the relay of this checkout or, where it is not built,
-- with its stand-in (TESTS/sheets/_relay.lua). In a file of their own: the time limit of a spec file (.testing.lua,
-- `timeouts.file_ms`) holds per file, and each of these starts a relay.

local sheet = require("testing.sheet")
local takes_standin = require("TESTS.nvim.helpers.standin_sheet")

local this = vim.fs.normalize(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))
local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(this)))

describe("test sheets with either relay", function()
  for _, path in ipairs(sheet.files(root .. "/TESTS/sheets")) do
    local s, err = sheet.load(path)
    if s and s.engine ~= "multi" and takes_standin(s) then
      it(sheet.spec_name(s), function()
        assert(s, err)
        sheet.check(s, { root = root })
      end)
    end
  end
end)
