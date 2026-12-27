-- TESTS/nvim/export_path_blanks_spec.lua -- the path of an export is the rest of the line, never its first word.
--
-- `:MDView! log export my log.txt` must write "my log.txt" and leave the file "my" alone. Driven through the real
-- `:MDView` command with real files in a temporary folder; `diagnose` is a recorder, so nothing is probed.

describe("mdview.bindings.usrcmds path with blanks", function()
  it("writes the named file and leaves the one of its first word alone", function()
    local module = "mdview.bindings.usrcmds"
    local diagnose_module = "mdview.bindings.usrcmds.diagnose"
    local saved, saved_diagnose = package.loaded[module], package.loaded[diagnose_module]
    local diagnosed = {}
    package.loaded[module] = nil
    package.loaded[diagnose_module] = {
      run = function(path)
        diagnosed[#diagnosed + 1] = path
      end,
    }

    local dir = vim.fs.normalize(vim.fn.tempname())
    vim.fn.mkdir(dir, "p")
    local cwd = vim.fn.getcwd()
    local notify = vim.notify
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.notify = function() end

    local function content(name)
      local f = io.open(dir .. "/" .. name, "rb")
      if not f then
        return nil
      end
      local text = f:read("*a")
      f:close()
      return text
    end

    local ok, err = pcall(function()
      vim.cmd("cd " .. vim.fn.fnameescape(dir))
      require(module).attach()
      for _, export in ipairs({ "log export", "breadcrumbs export" }) do
        local f = assert(io.open(dir .. "/my", "wb"))
        f:write("mine")
        f:close()
        local target = "my " .. export .. ".txt"
        vim.cmd("MDView! " .. export .. " " .. target)
        assert(content("my") == "mine", export .. ": the file of the first word was replaced")
        assert(content(target) ~= nil, export .. ": the named file was not written")
      end
      vim.cmd("MDView diagnose my report.txt")
      assert(diagnosed[1] == "my report.txt", "diagnose: path cut to " .. tostring(diagnosed[1]))
    end)

    vim.cmd("cd " .. vim.fn.fnameescape(cwd))
    vim.fn.delete(dir, "rf")
    vim.notify = notify
    pcall(vim.api.nvim_del_user_command, "MDView")
    package.loaded[module], package.loaded[diagnose_module] = saved, saved_diagnose
    assert(ok, err)
  end)
end)
