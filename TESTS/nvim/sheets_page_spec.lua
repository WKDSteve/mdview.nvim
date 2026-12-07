-- @cache-inputs TESTS/sheets/ TESTS/__snapshots__/ src/client/ native/server/ native/wasm-render/src/
---@diagnostic disable: undefined-global

-- The sheets with a real page (engine "multi": an editor child and a browser), see sheets_spec.lua. In a file of
-- their own: the time limit of a spec file (.testing.lua, `timeouts.file_ms`) holds per file, and these are the slow ones.

local sheet = require("testing.sheet")

local this = vim.fs.normalize(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))
local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(this)))

describe("test sheets with a page", function()
  for _, path in ipairs(sheet.files(root .. "/TESTS/sheets")) do
    local s, err = sheet.load(path)
    if s and s.engine == "multi" then
      it(sheet.spec_name(s), function()
        assert(s, err)
        local res = sheet.check(s, { root = root })
        -- The leg of CI that has Playwright also builds the relay and the client: a skip there is a broken setup,
        -- not a machine without them. The one exception is a sheet that wants another plugin beside the checkout.
        if res.status == "skip" and vim.env.CI and vim.env.TESTING_PLAYWRIGHT_DIR then
          local why = tostring(res.skipped)
          assert(why:find("no checkout of", 1, true), "a page sheet did not run in CI: " .. why)
        end
      end)
    end
  end
end)
