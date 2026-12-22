---@module 'tests.nvim.min_version_spec'
-- The minimum Neovim version is promised in several places and exercised in one: the leg `ubuntu-min` of
-- .github/workflows/ci.yml (`ci.workflow.min_nvim` in .testing.lua). A promise no job runs drifts silently, so this
-- spec fails when the floor moves in only some of them.
-- @cache-inputs .github/workflows/ci.yml README.md docs/installation.md docs/diff-harness.md doc/mdview.txt lua/mdview/health.lua

---@diagnostic disable: undefined-global

local this = vim.fs.normalize(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))
local root = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(this)))

---@param rel string path relative to the repository root
---@return string
local function read(rel)
  local f = assert(io.open(root .. "/" .. rel, "rb"), "missing file: " .. rel)
  local text = f:read("*a")
  f:close()
  return text
end

describe("minimum Neovim version", function()
  it("is run by a CI leg and promised with the same minor version everywhere", function()
    local minor = read(".github/workflows/ci.yml"):match("nvim:%s*v0%.(%d+)%.%d+")
    assert(minor, "ci.yml has no leg on the minimum version")
    local floor = vim.pesc("0." .. minor)

    for rel, promise in pairs({
      ["README.md"] = "Neovim%-" .. floor .. "%%2B",
      ["docs/installation.md"] = "Neovim " .. floor .. "%+",
      ["docs/diff-harness.md"] = "Neovim " .. floor .. "%+",
      ["doc/mdview.txt"] = "Neovim >= " .. floor .. "%f[%D]",
      ["lua/mdview/health.lua"] = 'has%("nvim%-' .. floor .. '"%)',
    }) do
      assert.is_truthy(read(rel):find(promise), rel .. " does not promise Neovim 0." .. minor)
    end
  end)
end)
