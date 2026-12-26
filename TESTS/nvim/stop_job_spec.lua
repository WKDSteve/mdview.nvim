---@module 'tests.nvim.stop_job_spec'
-- A running job is stopped without `jobstop` on Windows, where that also ends unrelated processes.

---@diagnostic disable: undefined-global

local browser = require("mdview.adapter.browser")
local stop_job = require("mdview.helper.stop_job")
local fn = vim.fn

describe("stopping a job", function()
  local real_stop = fn.jobstop
  local stops, job

  before_each(function()
    stops = 0
    fn.jobstop = function(id)
      stops = stops + 1
      return real_stop(id)
    end
    job = fn.jobstart({ vim.v.progpath, "--clean", "--headless" })
    assert.is_true(job > 0)
  end)

  after_each(function()
    fn.jobstop = real_stop
    if fn.jobwait({ job }, 0)[1] == -1 then
      real_stop(job)
    end
  end)

  local expected = fn.has("win32") == 1 and 0 or 1

  it("ends the job's process", function()
    stop_job(job)
    assert.are_not.equal(-1, fn.jobwait({ job }, 5000)[1])
    assert.are.equal(expected, stops)
  end)

  it("is what closing a browser handle does", function()
    assert.is_true(browser.close({ job_id = job }))
    assert.are_not.equal(-1, fn.jobwait({ job }, 5000)[1])
    assert.are.equal(expected, stops)
  end)

  it("does nothing on a job that already ended", function()
    real_stop(job)
    fn.jobwait({ job }, 5000)
    assert.has_no.errors(function()
      stop_job(job)
    end)
  end)
end)
