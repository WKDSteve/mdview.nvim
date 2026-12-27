---@module 'tests.nvim.browser_focus_policy_spec'
-- `browser.focus = "nvim"` on Windows: the focus script runs under the
-- machine's execution policy (no policy switch), and a refusal is said once.
-- `jobstart` is a stand-in: nothing is started.

---@diagnostic disable: undefined-global, duplicate-set-field

local MODULE = "mdview.adapter.browser"
local NOTIFY = "lib.nvim.notify"

-- What Windows PowerShell 5.1 writes on a German machine: the text is
-- translated, the category and the error id are not.
local REFUSED_DE = {
  "Die Datei x.ps1 kann nicht geladen werden, da die Ausfuehrung von Skripts deaktiviert ist.",
  "    + CategoryInfo          : Sicherheitsfehler: (:) [], PSSecurityException",
  "    + FullyQualifiedErrorId : UnauthorizedAccess",
  "",
}

describe("the Windows focus script and the execution policy", function()
  local browser, jobs, warnings, saved

  before_each(function()
    jobs, warnings = {}, {}
    saved = {
      has = rawget(vim.fn, "has"),
      jobstart = rawget(vim.fn, "jobstart"),
      module = package.loaded[MODULE],
      notify = package.loaded[NOTIFY],
    }
    vim.fn.has = function(feature)
      return feature == "win32" and 1 or 0
    end
    vim.fn.jobstart = function(cmd, opts)
      jobs[#jobs + 1] = { cmd = cmd, opts = opts }
      return #jobs
    end
    package.loaded[NOTIFY] = {
      create = function()
        return {
          notify = function(message, level)
            warnings[#warnings + 1] = { message = message, level = level }
          end,
        }
      end,
    }
    package.loaded[MODULE] = nil
    browser = require(MODULE)
  end)

  after_each(function()
    vim.fn.has = saved.has
    vim.fn.jobstart = saved.jobstart
    package.loaded[MODULE] = saved.module
    package.loaded[NOTIFY] = saved.notify
  end)

  local function open()
    assert.is_not_nil(browser.open("http://localhost:1/?a=1&b=2", { focus = "nvim" }))
    local job = jobs[#jobs - 1]
    assert.are.equal("powershell", (job.cmd[1]:match("[^/\\]*$"):gsub("%.exe$", "")))
    return job
  end

  it("passes no policy switch", function()
    local job = open()
    local line = table.concat(job.cmd, " "):lower()
    assert.is_nil(line:find("bypass", 1, true), line)
    assert.is_nil(line:find("executionpolicy", 1, true), line)
    assert.are.equal("-File", job.cmd[#job.cmd - 1])
    vim.fn.delete(job.cmd[#job.cmd])
  end)

  it("says once that the script was refused and removes it", function()
    for _ = 1, 2 do
      local job = open()
      local script = job.cmd[#job.cmd]
      assert.is_function(job.opts.on_stderr, "stderr of the script is not read")
      job.opts.on_stderr(1, REFUSED_DE)
      job.opts.on_exit(1, 1)
      assert.are.equal(0, vim.fn.filereadable(script))
    end
    assert.are.equal(1, #warnings)
    assert.are.equal(vim.log.levels.WARN, warnings[1].level)
    assert.is_not_nil(warnings[1].message:find("execution policy", 1, true))
  end)

  it("stays quiet on any other output of the script", function()
    local job = open()
    assert.is_function(job.opts.on_stderr, "stderr of the script is not read")
    job.opts.on_stderr(1, { "    + FullyQualifiedErrorId : UnauthorizedAccessException,AddType" })
    job.opts.on_stderr(1, { "" })
    job.opts.on_exit(1, 0)
    assert.are.equal(0, #warnings)
  end)
end)
