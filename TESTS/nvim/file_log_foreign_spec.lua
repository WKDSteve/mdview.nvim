-- TESTS/nvim/file_log_foreign_spec.lua -- `:MDView file-log on <path>` appends to no file that is not an mdview log.
--
-- Driven through the file-log actions with real files in a temporary folder; nothing is started.

describe("mdview.bindings.usrcmds.file_log on a file that is there", function()
  it("leaves a file of the user's alone and goes on with its own log", function()
    local log = require("mdview.adapter.log")
    local file_log = require("mdview.bindings.usrcmds.file_log")
    local enabled0, path0 = log.file_log_state()

    local dir = vim.fs.normalize(vim.fn.tempname())
    vim.fn.mkdir(dir, "p")
    local notify = vim.notify
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.notify = function() end

    local function write(path, text)
      local f = assert(io.open(path, "wb"))
      f:write(text)
      f:close()
    end
    local function content(path)
      local f = assert(io.open(path, "rb"))
      local text = f:read("*a")
      f:close()
      return text
    end
    local function state()
      local on, path = log.file_log_state()
      return on, (path:gsub("\\", "/"))
    end

    local ok, err = pcall(function()
      local mine, own, empty, new = dir .. "/notes.md", dir .. "/own.log", dir .. "/empty.log", dir .. "/new.log"
      write(mine, "# my notes\n")
      write(own, "[mdview.runner]  earlier line\n")
      write(empty, "")
      log.set_file_log(false)
      log.set_file_log_path(nil)

      file_log.on(mine)
      local on, path = state()
      assert(not on, "a foreign file: logging stays off")
      assert(path ~= mine, "a foreign file: its path is not taken")
      log.append("line", "[mdview.runner] ")
      assert(content(mine) == "# my notes\n", "a foreign file is as it was")

      for _, target in ipairs({ own, empty, new }) do
        log.set_file_log(false)
        file_log.on(target)
        on, path = state()
        assert(on and path == target, "logging goes to " .. target)
      end
      file_log.on(own)
      log.append("more", "[mdview.runner] ")
      assert(content(own):find("earlier line", 1, true), "the own log keeps what it had")
      assert(content(own):find("more", 1, true), "and is appended to")

      -- named while logging is on: the old path stays, on and `path` alike
      for _, name in ipairs({ file_log.on, file_log.path }) do
        name(mine)
        on, path = state()
        assert(on and path == own, "the log in use stays")
        log.append("again", "[mdview.runner] ")
        assert(content(mine) == "# my notes\n", "a foreign file is as it was")
      end

      -- named while off, then switched on without a path
      log.set_file_log(false)
      file_log.path(mine)
      file_log.on()
      assert(not state(), "`on` refuses the foreign file that was set")
      file_log.toggle()
      assert(not state(), "`toggle` too")
      assert(content(mine) == "# my notes\n", "a foreign file is as it was")
    end)

    vim.notify = notify
    log.set_file_log(enabled0)
    log.set_file_log_path(path0)
    vim.fn.delete(dir, "rf")
    assert(ok, err)
  end)
end)
