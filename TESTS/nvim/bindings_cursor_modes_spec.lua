---@module 'tests.nvim.bindings_cursor_modes_spec'
-- docs/BINDINGS.md (read by `:Bindings`) names every mode of `:MDView cursor`.

---@diagnostic disable: undefined-global

local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h:h")

local function read(path)
  return table.concat(vim.fn.readfile(root .. "/" .. path), "\n")
end

describe("BINDINGS.md and :MDView cursor", function()
  it("names every mode the command knows", function()
    local row = read("docs/BINDINGS.md"):match("[^\n]*:MDView cursor %[mode%][^\n]*")
    assert.is_truthy(row, "no row for :MDView cursor")
    for _, mode in ipairs(require("mdview.bindings.usrcmds.cursor").modes) do
      assert.is_truthy(row:find("`" .. mode .. "`", 1, true), "missing mode: " .. mode)
    end
  end)
end)
