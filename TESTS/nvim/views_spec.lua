---@module 'tests.nvim.views_spec'
-- The tasks and testing views: their Markdown from a stubbed source, only with
-- the plugin there, outside text escaped, and a link leading to its file.

---@diagnostic disable: undefined-global

local views = require("mdview.core.views")

local STUBBED = { "tasks_nvim.scan", "testing.state" }

describe("generated views", function()
  local saved

  before_each(function()
    saved = {}
    for _, name in ipairs(STUBBED) do
      saved[name] = { package.loaded[name], package.preload[name] }
      package.loaded[name] = nil
    end
  end)
  after_each(function()
    for _, name in ipairs(STUBBED) do
      package.loaded[name], package.preload[name] = saved[name][1], saved[name][2]
    end
  end)

  it("tasks: open tasks by area, urgent first, titles escaped, long areas cut", function()
    local open = {
      { area = "b", id = "b/two", status = "open", title = "Two", path = "/vault/b/two.md" },
      { area = "a", id = "a/one", status = "doing", prio = 1, title = "```private | x", path = "/vault/a/one.md" },
    }
    for i = 1, 20 do
      open[#open + 1] = { area = "a", id = "a/n" .. i, status = "open", prio = 3, title = ("n%02d"):format(i) }
    end
    package.loaded["tasks_nvim.scan"] = {
      open_tasks = function()
        return open, 0, {}
      end,
    }
    local ctx = {}
    local text = table.concat(views.known.tasks.render(ctx), "\n")
    assert.is_truthy(text:find("22 open tasks in 2 areas", 1, true), text)
    assert.is_true(text:find("## a (21)", 1, true) < text:find("## b (1)", 1, true))
    assert.is_truthy(text:find("| doing | 1 | [\\`\\`\\`private \\| x](task/a/one) |", 1, true), text)
    assert.is_true(text:find("task/a/one", 1, true) < text:find("task/a/n1)", 1, true))
    assert.is_truthy(text:find("6 more.", 1, true), text)
    assert.is_nil(text:find("n15", 1, true))
    assert.are.equal("/vault/a/one.md", (views.known.tasks.open_target("task/a/one", ctx)))
    assert.is_nil(views.known.tasks.open_target("task/../../etc/passwd", ctx))
  end)

  it("tasks: an error of the engine is shown", function()
    package.loaded["tasks_nvim.scan"] = {
      open_tasks = function()
        return nil, "no vault"
      end,
    }
    local text = table.concat(views.known.tasks.render({}), "\n")
    assert.is_truthy(text:find("no vault", 1, true), text)
  end)

  it("testing: counts and failures of the stored run", function()
    package.loaded["testing.state"] = {
      load = function(root)
        assert.are.equal("/proj", root)
        return {
          cases = {
            { id = "1", file = "TESTS/a_spec.lua", line = 7, status = "pass", name = "fine" },
            { id = "2", file = "TESTS/a_spec.lua", line = 12, status = "fail", name = "adds", message = "2 <> 3" },
          },
        }
      end,
      snapshot = function()
        return {
          run = "r1",
          ts = 0,
          partial = false,
          cases = 2,
          failed = 1,
          stale = 0,
          summary = { pass = 1, fail = 1 },
        }
      end,
    }
    local ctx = { root = "/proj" }
    local text = table.concat(views.known.testing.render(ctx), "\n")
    assert.is_truthy(text:find("**Red**: 1 of 2 cases failed", 1, true), text)
    assert.is_truthy(text:find("1 pass, 1 fail", 1, true), text)
    assert.is_truthy(text:find("(case/1) **adds**: 2 \\<\\> 3", 1, true), text)
    assert.is_nil(text:find("fine", 1, true))
    local file, line = views.known.testing.open_target("case/1", ctx)
    assert.are.same({ "/proj/TESTS/a_spec.lua", 12 }, { file, line })
  end)

  it("a view whose plugin is missing is not offered", function()
    package.preload["testing.state"] = function()
      error("not installed")
    end
    assert.is_false(views.available("testing"))
    local said
    local notify = vim.notify
    vim.notify = function(msg)
      said = msg
    end
    local ok = views.open("testing")
    vim.wait(100, function()
      return said ~= nil
    end)
    vim.notify = notify
    assert.is_false(ok)
    assert.is_truthy(tostring(said):find("needs testing.nvim", 1, true))
  end)

  it("open registers the view as a generated view of its own room", function()
    package.loaded["testing.state"] = {
      load = function()
        return { cases = {} }
      end,
      snapshot = function()
        return { cases = 0, failed = 0, stale = 0 }
      end,
    }
    local mdview = require("mdview")
    local open, asked = mdview.open, nil
    mdview.open = function(opts)
      asked = opts
      return true
    end
    local wins = #vim.api.nvim_list_wins()
    local ok = views.open("testing")
    mdview.open = open
    assert.is_true(ok)
    assert.are.equal("mdview://view/testing.md", asked.name)
    assert.is_truthy(table.concat(asked.render(asked.bufnr), "\n"):find("No run recorded", 1, true))
    assert.are.equal(wins + 1, #vim.api.nvim_list_wins())
    vim.api.nvim_buf_delete(asked.bufnr, { force = true })
  end)

  it("a click from the view's own split opens the file in the big window", function()
    local file = vim.fn.tempname() .. ".md"
    vim.fn.writefile({ "one", "two" }, file)
    local big = vim.api.nvim_get_current_win()
    local view_buf = vim.api.nvim_create_buf(false, true)
    vim.cmd(("botright 3split | buffer %d"):format(view_buf))
    local small = vim.api.nvim_get_current_win()
    local big_height = vim.api.nvim_win_get_height(big)

    -- the preview follows the buffers that are entered: the document of the big
    -- window must not be one of them
    local entered = {}
    local group = vim.api.nvim_create_augroup("views_spec_entered", { clear = true })
    vim.api.nvim_create_autocmd("BufEnter", {
      group = group,
      callback = function(args)
        entered[#entered + 1] = args.buf
      end,
    })

    views._clicked({
      open_target = function()
        return file, 2
      end,
    }, { buf = view_buf }, "x")
    vim.api.nvim_del_augroup_by_id(group)
    assert.are.same({ vim.api.nvim_get_current_buf() }, entered)

    local opened = vim.api.nvim_get_current_win()
    local height, line = vim.api.nvim_win_get_height(opened), vim.api.nvim_win_get_cursor(opened)[1]
    local small_height = vim.api.nvim_win_get_height(small)
    local file_buf = vim.api.nvim_win_get_buf(opened)
    vim.api.nvim_win_close(opened, true)
    vim.api.nvim_win_close(small, true)
    vim.api.nvim_buf_delete(file_buf, { force = true })
    vim.api.nvim_buf_delete(view_buf, { force = true })
    vim.fn.delete(file)

    assert.are.equal(2, line)
    assert.is_true(height >= math.floor(big_height / 2) - 1, ("a file of %d lines"):format(height))
    assert.are.equal(3, small_height)
  end)
end)
