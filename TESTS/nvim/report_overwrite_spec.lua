---@module 'tests.nvim.report_overwrite_spec'
-- :MDView log export, breadcrumbs export and diagnose with a path that holds a file of the user: asked first, `!`
-- replaces it, without a UI it is refused; a folder and a missing folder are said, too.

---@diagnostic disable: undefined-global, duplicate-set-field

local ui_reset = require("TESTS.nvim.helpers.ui_reset")

local OLD = "the only copy\n"

describe(":MDView reports and a file that is there", function()
  local dir, path, said, asked, answer, real, had_command

  local function content()
    local f = assert(io.open(path, "rb"))
    local text = f:read("*a")
    f:close()
    return text
  end
  local function heard(text)
    return table.concat(said, "\n"):find(text, 1, true) ~= nil
  end
  local function run(command, bang)
    vim.cmd(("MDView%s %s %s"):format(bang and "!" or "", command, vim.fn.fnameescape(path)))
  end

  before_each(function()
    ui_reset.snapshot()
    had_command = vim.fn.exists(":MDView") == 2
    require("mdview.bindings.usrcmds").attach()
    dir = vim.fs.normalize(vim.fn.tempname())
    vim.fn.mkdir(dir, "p")
    path = dir .. "/notes.md"
    vim.fn.writefile({ "the only copy" }, path)
    said, asked, answer = {}, {}, nil
    local dialog = require("lib.nvim.ui.dialog")
    real = { notify = vim.notify, uis = vim.api.nvim_list_uis, ask = dialog.ask }
    vim.notify = function(msg)
      said[#said + 1] = tostring(msg)
    end
    vim.api.nvim_list_uis = function()
      return { {} }
    end
    dialog.ask = function(opts)
      asked[#asked + 1] = opts
      answer = opts.on_answer
      return "native"
    end
  end)
  after_each(function()
    vim.notify, vim.api.nvim_list_uis = real.notify, real.uis
    require("lib.nvim.ui.dialog").ask = real.ask
    vim.fn.delete(dir, "rf")
    if not had_command then
      vim.api.nvim_del_user_command("MDView")
    end
    ui_reset.restore()
  end)

  for _, command in ipairs({ "log export", "breadcrumbs export", "diagnose" }) do
    it(command .. " asks, No first, and keeps the file on a no", function()
      run(command)
      assert.are.equal(1, #asked)
      assert.are.equal(2, asked[1].default)
      assert.is_truthy(asked[1].question:find("notes.md", 1, true))
      assert.are.equal(OLD, content())
      answer(false)
      assert.are.equal(OLD, content())
      assert.is_true(heard("not written: cancelled"))
    end)

    it(command .. " replaces it after a yes", function()
      run(command)
      answer(true)
      assert.are_not.equal(OLD, content())
      assert.is_true(heard("written to"))
    end)

    it(command .. " leaves a file that changed while the question was open", function()
      run(command)
      vim.fn.writefile({ "written by somebody else" }, path)
      answer(true)
      assert.are.equal("written by somebody else\n", content())
      assert.is_true(heard("has changed since the question"))
    end)

    it(command .. " with ! replaces it without a question", function()
      run(command, true)
      assert.are.equal(0, #asked)
      assert.are_not.equal(OLD, content())
    end)

    it(command .. " refuses where nobody can answer", function()
      vim.api.nvim_list_uis = function()
        return {}
      end
      run(command)
      assert.are.equal(0, #asked)
      assert.are.equal(OLD, content())
      assert.is_true(heard("exists and was not overwritten"))
    end)

    it(command .. " says that the path is a folder, or that its folder is missing", function()
      path = dir
      run(command, true)
      assert.is_true(heard("it is a folder"))
      path = dir .. "/missing/notes.md"
      run(command)
      assert.is_true(heard("there is no folder"))
      assert.are.equal(0, vim.fn.isdirectory(dir .. "/missing"))
    end)
  end

  it("the Lua call refuses, and replaces with force", function()
    local diagnostics = require("mdview.diagnostics")
    local written, err = diagnostics.run(path)
    assert.is_nil(written)
    assert.is_truthy(err:find("exists and was not overwritten", 1, true))
    assert.are.equal(OLD, content())
    assert.are.equal(path, (diagnostics.run(path, { force = true })))
    assert.are_not.equal(OLD, content())
  end)

  it("the default below stdpath('log') is written anew each time", function()
    for _ = 1, 2 do
      vim.cmd("MDView breadcrumbs export")
    end
    assert.are.equal(0, #asked)
    assert.is_false(heard("not written"))
  end)
end)
