-- @cache-inputs TESTS/sheets/ TESTS/__snapshots__/ src/client/ native/server/ native/wasm-render/src/
---@diagnostic disable: undefined-global

-- The live checks of TESTS/sheets/*.sheet.lua (testing.sheet): each sheet is one case named
-- `sheet:<id>`, run by the RPC klicker in a child editor of its own; `testing sheets report` lists
-- them with this result. The sheets with a real page (engine "multi") run in sheets_page_spec.lua, the ones that take
-- the stand-in relay too in sheets_standin*_spec.lua.

local sheet = require("testing.sheet")
local group_of = require("TESTS.nvim.helpers.standin_sheet")

local this = vim.fs.normalize(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))
local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(this)))

describe("test sheets", function()
  for _, path in ipairs(sheet.files(root .. "/TESTS/sheets")) do
    local s, err = sheet.load(path)
    -- a sheet that does not load stays here, so it is red in one place
    if not (s and (s.engine == "multi" or group_of(s))) then
      it(s and sheet.spec_name(s) or path, function()
        assert(s, err)
        sheet.check(s, { root = root })
      end)
    end
  end
end)
