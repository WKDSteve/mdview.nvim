---@module 'tests.nvim.buffer_groups_spec'
-- Open files that belong together (core/buffer_groups): who says which group a
-- file is in, how the colors are handed out, and what the bars send.

---@diagnostic disable: undefined-global, duplicate-set-field

local groups = require("mdview.core.buffer_groups")
local tab_bar = require("mdview.core.tab_bar")
local bcfg = require("mdview.config.browser")
local state = require("mdview.core.state")

describe("buffer groups", function()
  local saved, bufs_before, warnings

  before_each(function()
    saved = {
      notify = vim.notify,
      get_server = state.get_server,
      buffer_colors = bcfg.defaults.buffer_colors,
      buffer_bar = bcfg.defaults.buffer_bar,
      group_bar = bcfg.defaults.group_bar,
    }
    warnings = {}
    vim.notify = function(msg)
      warnings[#warnings + 1] = msg
    end
    state.get_server = function()
      return {}
    end
    bcfg.defaults.buffer_colors = false
    bcfg.defaults.buffer_bar, bcfg.defaults.group_bar = true, true
    groups._reset()
    tab_bar._reset()
    bufs_before = {}
    for _, b in ipairs(vim.api.nvim_list_bufs()) do
      bufs_before[b] = true
    end
  end)

  after_each(function()
    vim.notify, state.get_server = saved.notify, saved.get_server
    bcfg.defaults.buffer_colors = saved.buffer_colors
    bcfg.defaults.buffer_bar, bcfg.defaults.group_bar = saved.buffer_bar, saved.group_bar
    groups._reset()
    for _, b in ipairs(vim.api.nvim_list_bufs()) do
      if not bufs_before[b] then
        vim.api.nvim_buf_delete(b, { force = true })
      end
    end
  end)

  local root = vim.fs.normalize(vim.fn.tempname())

  --- A listed buffer for the file `rel` under the spec's folder.
  local function buf_for(rel)
    local buf = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_name(buf, root .. "/" .. rel)
    return buf
  end

  --- Entries of the buffer bar by buffer number.
  local function entries()
    local out = {}
    for _, e in ipairs(tab_bar.fields().buffers) do
      out[e.id] = e
    end
    return out
  end

  --- The group of a file is its first folder.
  local function by_folder(path)
    local dir = path:match("^" .. vim.pesc(root) .. "/([^/]+)/")
    return dir and { key = dir, label = "Group " .. dir } or nil
  end

  it("sends nothing new without a provider or a setting", function()
    local a, b = buf_for("one/a.md"), buf_for("two/b.md")
    local e = entries()
    assert.is_nil(e[a].group)
    assert.is_nil(e[b].group)
    assert.is_false(vim.tbl_contains(vim.tbl_keys(e[a]), "group"))
  end)

  it("gives the buffers of two groups different colors and the label", function()
    groups.register("spec", by_folder)
    local a1, a2, b = buf_for("one/a.md"), buf_for("one/c.md"), buf_for("two/b.md")
    local e = entries()
    assert.equals("Group one", e[a1].group.label)
    assert.equals(e[a1].group.color, e[a2].group.color)
    assert.is_not.equals(e[a1].group.color, e[b].group.color)
  end)

  it("sends no group while only one is open", function()
    groups.register("spec", by_folder)
    local a1 = buf_for("one/a.md")
    buf_for("one/c.md")
    assert.is_nil(entries()[a1].group)
  end)

  it("keeps the color of a group while one of its buffers is listed, also when another group goes", function()
    groups.register("spec", by_folder)
    local a1, a2 = buf_for("one/a.md"), buf_for("one/c.md")
    local b = buf_for("two/b.md")
    local before = entries()
    local color_a, color_b = before[a1].group.color, before[b].group.color
    vim.api.nvim_buf_delete(a1, { force = true })
    local after = entries()
    assert.equals(color_a, after[a2].group.color)
    assert.equals(color_b, after[b].group.color)
    -- a third group comes: neither of the two changes
    local c = buf_for("three/x.md")
    local third = entries()
    assert.equals(color_a, third[a2].group.color)
    assert.equals(color_b, third[b].group.color)
    assert.is_not.equals(color_a, third[c].group.color)
    assert.is_not.equals(color_b, third[c].group.color)
    -- the first group goes altogether and a new one comes: the second keeps its color
    vim.api.nvim_buf_delete(a2, { force = true })
    local d = buf_for("four/y.md")
    local last = entries()
    assert.equals(color_b, last[b].group.color)
    assert.is_not.equals(last[b].group.color, last[d].group.color)
    assert.is_not.equals(last[c].group.color, last[d].group.color)
  end)

  it("hands out eight different colors, and repeats them from the ninth group on", function()
    groups.register("spec", by_folder)
    local seen, ids = {}, {}
    for i = 1, 9 do
      ids[i] = buf_for(("g%d/f.md"):format(i))
    end
    local e = entries()
    for i = 1, 8 do
      assert.is_nil(seen[e[ids[i]].group.color])
      seen[e[ids[i]].group.color] = true
    end
    assert.is_true(seen[e[ids[9]].group.color])
  end)

  it("a provider that raises leaves the buffers without a group, warns once, and the bar stands", function()
    groups.register("broken", function()
      error("boom")
    end)
    local a = buf_for("one/a.md")
    buf_for("two/b.md")
    assert.is_nil(entries()[a].group)
    entries()
    assert.equals(1, #warnings)
    assert.truthy(warnings[1]:find("broken", 1, true))
  end)

  it("a provider that answers something else is ignored, with one warning", function()
    groups.register("odd", function()
      return { key = 5 }
    end)
    local a = buf_for("one/a.md")
    buf_for("two/b.md")
    assert.is_nil(entries()[a].group)
    assert.equals(1, #warnings)
  end)

  it("cuts a long label by characters, never inside one", function()
    local label = ("a"):rep(119) .. "ü" .. "tail"
    groups.register("spec", function(path)
      return { key = path:match("/(%a+)/[^/]+$") or "x", label = label }
    end)
    local a = buf_for("one/a.md")
    buf_for("two/b.md")
    local got = entries()[a].group.label
    assert.equals(120, vim.fn.strchars(got))
    assert.is_true(vim.endswith(got, "ü"))
    assert.is_true(pcall(vim.fn.json_encode, got))
  end)

  it("a label or key that is not valid UTF-8 is no group, with one warning", function()
    groups.register("spec", function(path)
      return { key = path:match("/(%a+)/[^/]+$") or "x", label = "bad\255" }
    end)
    local a = buf_for("one/a.md")
    buf_for("two/b.md")
    assert.is_nil(entries()[a].group)
    entries()
    assert.equals(1, #warnings)
  end)

  it("a provider taken back no longer groups", function()
    groups.register("spec", by_folder)
    local a = buf_for("one/a.md")
    buf_for("two/b.md")
    assert.is_table(entries()[a].group)
    assert.is_true(groups.unregister("spec"))
    assert.is_nil(entries()[a].group)
  end)

  it("remembers the group of a path, and asks again for a renamed buffer", function()
    local calls = 0
    groups.register("spec", function(path)
      calls = calls + 1
      return by_folder(path)
    end)
    local a = buf_for("one/a.md")
    buf_for("two/b.md")
    buf_for("three/c.md")
    entries()
    local n = calls
    entries()
    entries()
    assert.equals(n, calls)
    vim.api.nvim_buf_set_name(a, root .. "/two/renamed.md")
    local e = entries()
    assert.is_true(calls > n)
    assert.equals("Group two", e[a].group.label)
  end)

  it("browser.buffer_colors = 'off' switches providers off too", function()
    groups.register("spec", by_folder)
    local a = buf_for("one/a.md")
    buf_for("two/b.md")
    bcfg.defaults.buffer_colors = "off"
    assert.is_nil(entries()[a].group)
  end)

  it("browser.buffer_colors = 'project' makes a group of each repository", function()
    local one, two = root .. "/p1", root .. "/p2"
    vim.fn.mkdir(one .. "/.git", "p")
    vim.fn.mkdir(two .. "/.git", "p")
    vim.fn.mkdir(one .. "/sub", "p")
    bcfg.defaults.buffer_colors = "project"
    local a = buf_for("p1/sub/a.md")
    local a2 = buf_for("p1/b.md")
    local b = buf_for("p2/c.md")
    local e = entries()
    assert.equals("p1", e[a].group.label)
    assert.equals(e[a].group.color, e[a2].group.color)
    assert.is_not.equals(e[a].group.color, e[b].group.color)
    vim.fn.delete(root, "rf")
  end)

  it("browser.buffer_colors as a list of folders makes a group of each direct subfolder", function()
    bcfg.defaults.buffer_colors = { root }
    local a = buf_for("one/deep/a.md")
    local b = buf_for("two/b.md")
    local loose = buf_for("loose.md")
    local e = entries()
    assert.equals("one", e[a].group.label)
    assert.equals("two", e[b].group.label)
    assert.is_nil(e[loose].group)
  end)

  it("a listed folder may be reached through a link", function()
    vim.fn.mkdir(root .. "/one", "p")
    vim.fn.mkdir(root .. "/two", "p")
    local folder = vim.fs.normalize(assert(vim.uv.fs_realpath(root)), { expand_env = false })
    local link = root .. "-link"
    local linked, why = vim.uv.fs_symlink(folder, link, { dir = true, junction = true })
    if not linked then
      print("n/a  this system lets the account make no link to a folder: " .. tostring(why))
      return
    end
    local real, looked = vim.uv.fs_realpath, 0
    local ok, err = pcall(function()
      -- the names of the buffers have the real folder
      local a, b = vim.fn.bufadd(folder .. "/one/a.md"), vim.fn.bufadd(folder .. "/two/b.md")
      vim.bo[a].buflisted, vim.bo[b].buflisted = true, true
      bcfg.defaults.buffer_colors = { link }
      vim.uv.fs_realpath = function(...)
        looked = looked + 1
        return real(...)
      end
      local e = entries()
      assert.equals("one", e[a].group and e[a].group.label)
      assert.equals("two", e[b].group and e[b].group.label)
      assert.equals(1, looked, "the folder is resolved once, not per buffer")
    end)
    vim.uv.fs_realpath = real
    vim.uv.fs_unlink(link)
    assert.is_true(ok, err)
  end)

  -- On Windows a buffer keeps the name of the link it was opened through; elsewhere Neovim resolves it. So: with the
  -- names Neovim gives here, and with the ones it gives on Windows.
  for _, as_windows in ipairs({ false, true }) do
    it("a file may be opened through a link" .. (as_windows and " (names as on Windows)" or ""), function()
      local base = vim.fs.normalize(vim.fn.tempname(), { expand_env = false })
      vim.fn.mkdir(base .. "/real/one", "p")
      vim.fn.mkdir(base .. "/real/two", "p")
      vim.fn.mkdir(base .. "/real2/one", "p")
      base = vim.fs.normalize(assert(vim.uv.fs_realpath(base)), { expand_env = false })
      local folder, link = base .. "/real", base .. "/link"
      local linked, why = vim.uv.fs_symlink(folder, link, { dir = true, junction = true })
      if not linked then
        print("n/a  this system lets the account make no link to a folder: " .. tostring(why))
        return
      end
      local get_name, realpath = vim.api.nvim_buf_get_name, vim.uv.fs_realpath
      local ok, err = pcall(function()
        for _, case in ipairs({ { folder, link }, { link, folder }, { folder, folder }, { link, link } }) do
          local opened, listed = case[1], case[2]
          local what = vim.fs.basename(opened) .. " opened, " .. vim.fs.basename(listed) .. " listed"
          local names, bufs = {}, {}
          for i, path in ipairs({ opened .. "/one/a.md", opened .. "/two/b.md", base .. "/real2/one/c.md" }) do
            bufs[i] = vim.fn.bufadd(path)
            vim.bo[bufs[i]].buflisted = true
            names[bufs[i]] = path
          end
          if as_windows then
            vim.api.nvim_buf_get_name = function(buf)
              return names[buf] or get_name(buf)
            end
          end
          bcfg.defaults.buffer_colors = { listed }
          local e = entries()
          assert.equals("one", e[bufs[1]].group and e[bufs[1]].group.label, what)
          assert.equals("two", e[bufs[2]].group and e[bufs[2]].group.label, what)
          assert.is_nil(e[bufs[3]].group, what)

          -- the next redraws do not go to the disk, also for a file without a group
          local looked = 0
          vim.uv.fs_realpath = function(...)
            looked = looked + 1
            return realpath(...)
          end
          entries()
          entries()
          assert.equals(0, looked, "remembered: " .. what)
          -- asked again with the rest of the memo
          groups.invalidate()
          entries()
          assert.is_true(looked > 0, "forgotten: " .. what)

          vim.api.nvim_buf_get_name, vim.uv.fs_realpath = get_name, realpath
          for _, buf in ipairs(bufs) do
            vim.api.nvim_buf_delete(buf, { force = true })
          end
        end
      end)
      vim.api.nvim_buf_get_name, vim.uv.fs_realpath = get_name, realpath
      if not vim.uv.fs_unlink(link) then
        vim.uv.fs_rmdir(link)
      end
      vim.fn.delete(base, "rf")
      assert.is_true(ok, err)
    end)
  end

  it("a listed folder: a variable is resolved once, the rest is a name", function()
    vim.env.MDVIEW_SPEC_DIR = "elsewhere"
    local seen = {}
    vim.fn.mkdir(root .. "/3/a1", "p") -- what `a[1]` would be as a pattern
    for i, name in ipairs({ "with space", "$MDVIEW_SPEC_DIR", "a[1]", "50%", "#1", "`mkdir marker`" }) do
      vim.env.MDVIEW_SPEC_BASE = root .. "/" .. i .. "/" .. name
      bcfg.defaults.buffer_colors = { "$MDVIEW_SPEC_BASE" }
      groups._reset()
      local a, b = buf_for(i .. "/" .. name .. "/one/a.md"), buf_for(i .. "/" .. name .. "/two/b.md")
      local e = entries()
      seen[#seen + 1] = { name, e[a].group and e[a].group.label, e[b].group and e[b].group.label }
    end
    vim.env.MDVIEW_SPEC_DIR, vim.env.MDVIEW_SPEC_BASE = nil, nil
    assert.same({
      { "with space", "one", "two" },
      { "$MDVIEW_SPEC_DIR", "one", "two" },
      { "a[1]", "one", "two" },
      { "50%", "one", "two" },
      { "#1", "one", "two" },
      { "`mkdir marker`", "one", "two" },
    }, seen)
    assert.is_nil(vim.uv.fs_stat(vim.fn.getcwd() .. "/marker"), "nothing of a name is run")
  end)

  it("subfolders of a listed folder are told apart by their real names", function()
    vim.env.MDVIEW_SPEC_DIR = "elsewhere"
    bcfg.defaults.buffer_colors = { root }
    local a, b = buf_for("$MDVIEW_SPEC_DIR/a.md"), buf_for("elsewhere/b.md")
    local e = entries()
    vim.env.MDVIEW_SPEC_DIR = nil
    assert.same("$MDVIEW_SPEC_DIR", e[a].group and e[a].group.label)
    assert.same("elsewhere", e[b].group and e[b].group.label)
  end)

  it("browser.buffer_colors as a function is a provider of the setting; a provider wins over it", function()
    bcfg.defaults.buffer_colors = function()
      return { key = "all", label = "everything" }
    end
    local a, b = buf_for("one/a.md"), buf_for("two/b.md")
    -- one group only: nothing is sent
    assert.is_nil(entries()[a].group)
    groups.register("spec", function(path)
      if path:find("/two/", 1, true) then
        return { key = "special" }
      end
    end)
    local e = entries()
    assert.equals("everything", e[a].group.label)
    assert.equals("special", e[b].group.label)
  end)

  it("a function of the setting that raises warns once", function()
    bcfg.defaults.buffer_colors = function()
      error("nope")
    end
    local a = buf_for("one/a.md")
    buf_for("two/b.md")
    assert.is_nil(entries()[a].group)
    entries()
    assert.equals(1, #warnings)
  end)

  it("is in features.lua, needing a client from v0.4.21", function()
    local feature = require("mdview.core.features").get("buffer_colors")
    assert.is_table(feature)
    assert.is_true(feature.client)
    assert.equals("v0.4.21", feature.since)
    assert.is_false(feature.used({ buffer_colors = false }))
    assert.is_false(feature.used({ buffer_colors = "off" }))
    assert.is_true(feature.used({ buffer_colors = "project" }))
  end)
end)
