---@module 'tests.nvim.sheet_tab_lines_spec'
-- The test sheets read the tab stand-in (TESTS/sheets/tab_standin.mjs) through a pipe, one JSON line per message
-- (TESTS/sheets/_relay.lua `join_tab`). A pipe hands its output over in chunks that need not end at a line: a message
-- split over two chunks must still come through whole, else a sheet waits for it in vain.

---@diagnostic disable: undefined-global

local relay = dofile(vim.fn.getcwd() .. "/TESTS/sheets/_relay.lua")

describe("the lines of the tab stand-in", function()
  it("keeps a line split over two chunks until its end comes", function()
    local rest, lines = relay.split_lines("", '{"kind":"content","by')
    assert.are.same({}, lines)
    rest, lines = relay.split_lines(rest, 'tes":3,"tail":"x"}\n{"kind":4,')
    assert.are.same({ '{"kind":"content","bytes":3,"tail":"x"}' }, lines)
    assert.are.equal('{"kind":4,', rest)
  end)

  it("gives every whole line of one chunk, without the carriage return of Windows", function()
    local rest, lines = relay.split_lines("", "a\r\nb\n\nc")
    assert.are.same({ "a", "b" }, lines)
    assert.are.equal("c", rest)
  end)
end)
