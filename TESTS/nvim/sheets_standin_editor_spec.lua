-- @cache-inputs TESTS/sheets/ TESTS/any_file/ native/server/
---@diagnostic disable: undefined-global

-- The sheets about Neovim's side of the preview, which run with the relay of this checkout or, where it is not built,
-- with its stand-in (TESTS/sheets/_relay.lua). Here: what the editor shows besides a document.
-- Three files share them because of the time limit per spec file (TESTS/nvim/helpers/standin_sheet.lua).

local sheet = require("testing.sheet")
local group_of = require("TESTS.nvim.helpers.standin_sheet")

local this = vim.fs.normalize(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))
local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(this)))

describe("test sheets with either relay, other things of the editor", function()
  for _, path in ipairs(sheet.files(root .. "/TESTS/sheets")) do
    local s, err = sheet.load(path)
    if s and s.engine ~= "multi" and group_of(s) == "editor" then
      it(sheet.spec_name(s), function()
        assert(s, err)
        sheet.check(s, { root = root })
      end)
    end
  end
end)
