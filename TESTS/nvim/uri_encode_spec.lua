---@module 'tests.nvim.uri_encode_spec'
-- mdview.helper.uri encodes what goes into the relay's and the preview tab's
-- URLs. The literals below are what `vim.uri_encode` answered on 0.11 and 0.12:
-- they hold on every Neovim, and the second half compares with the running one.

---@diagnostic disable: undefined-global

local uri = require("mdview.helper.uri")
local normalize = require("mdview.helper.normalize")

-- An umlaut (two bytes), a space, "&" and "#", as a file name may have them.
local PATH = "C:/a b/\195\188 & c#d.md"

describe("mdview.helper.uri", function()
  it("escapes everything that separates the parts of a URL with rfc2396", function()
    assert.are.equal("C%3a%2fa%20b%2f%c3%bc%20%26%20c%23d.md", uri.encode(PATH, "rfc2396"))
  end)

  it("keeps the characters of a path by default", function()
    assert.are.equal("C:/a%20b/%c3%bc%20&%20c%23d.md", uri.encode(PATH))
    assert.are.equal(uri.encode(PATH), uri.encode(PATH, "rfc3986"))
  end)

  it("is what path_for_url puts into a URL", function()
    assert.are.equal("C%3a%2fa%20b%2f%c3%bc%20%26%20c%23d.md", normalize.path_for_url(PATH))
  end)

  it("answers one value, also for an empty string", function()
    assert.are.equal(1, select("#", uri.encode("a b")))
    assert.are.equal("", uri.encode(""))
  end)

  it("encodes every byte as the running Neovim does", function()
    -- 0.13 renamed the function; the old name is deprecated there.
    local builtin = vim.fn.has("nvim-0.13") == 1 and vim.uri.encode or vim.uri_encode
    for _, rfc in ipairs({ "rfc2396", "rfc3986" }) do
      for byte = 0, 255 do
        local char = string.char(byte)
        assert.are.equal(builtin(char, rfc), uri.encode(char, rfc), ("byte %d, %s"):format(byte, rfc))
      end
    end
  end)

  it("leaves no caller of the deprecated names in the plugin", function()
    local root = vim.fs.dirname(vim.fs.dirname(vim.api.nvim_get_runtime_file("lua/mdview/init.lua", false)[1]))
    local files = vim.fn.globpath(root, "**/*.lua", true, true)
    assert.is_true(#files > 50, "the search sees the modules of the plugin")
    local found = {}
    for _, file in ipairs(files) do
      for nr, line in ipairs(vim.fn.readfile(file)) do
        local code = line:gsub("%-%-.*$", "")
        if code:find("vim%.uri_%a+") then
          found[#found + 1] = ("%s:%d"):format(file, nr)
        end
      end
    end
    assert.are.same({}, found)
  end)

  it("leaves no caller of the deprecated names in the specs and sheets", function()
    local files = vim.fn.globpath(vim.fn.getcwd() .. "/TESTS", "**/*.lua", true, true)
    assert.is_true(#files > 50, "the search sees the specs")
    local found = {}
    for _, file in ipairs(files) do
      -- this spec compares with the running Neovim and picks the name itself
      if vim.fs.basename(file) ~= "uri_encode_spec.lua" then
        for nr, line in ipairs(vim.fn.readfile(file)) do
          local code = line:gsub("%-%-.*$", "")
          if code:find("vim%.uri_%a+") then
            found[#found + 1] = ("%s:%d"):format(vim.fs.basename(file), nr)
          end
        end
      end
    end
    assert.are.same({}, found)
  end)
end)
