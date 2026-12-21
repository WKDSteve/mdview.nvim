---@module 'tests.nvim.autocmds_lifecycle_spec'
-- The session's autocommands are attached and torn down as ONE unit. There is
-- no list of autocmd ids kept alongside (the old `autocmds_registry` mirror was
-- retired): the augroup itself is the record. So the properties worth pinning
-- are the ones that list used to guarantee -- stop removes everything, and a
-- second start works -- plus the one it never did: lib's own records go too.

---@diagnostic disable: undefined-global

local autocmds = require("mdview.bindings.autocmds")
local lib_autocmd = require("lib.nvim.bindings.autocmd")
local inbound_poll = require("mdview.adapter.inbound_poll")
local dispatcher = require("lib.nvim.bindings.autocmd.dispatcher")

local GROUP = "MdviewAutocmds"

-- attach() starts the inbound poller; nothing here needs a live one.
local orig_start, orig_stop = inbound_poll.start, inbound_poll.stop

---@return integer # how many autocmds Neovim itself still has in the session group
local function native_count()
  local ok, list = pcall(vim.api.nvim_get_autocmds, { group = GROUP })
  return ok and #list or 0
end

describe("session autocmds attach/teardown", function()
  -- The stubs live exactly as long as this block's cases: setup() installs them when
  -- the block starts, teardown() puts the originals back when it ends.
  setup(function()
    ---@diagnostic disable-next-line: duplicate-set-field
    inbound_poll.start = function() end
    ---@diagnostic disable-next-line: duplicate-set-field
    inbound_poll.stop = function() end
  end)

  teardown(function()
    inbound_poll.start, inbound_poll.stop = orig_start, orig_stop
  end)

  -- Every case starts and ends without the session group: no case leaves its
  -- autocmds behind, and none depends on what an earlier one attached.
  before_each(autocmds.teardown)
  after_each(autocmds.teardown)

  it("attach() registers the session's autocmds in one augroup", function()
    autocmds.attach()
    assert.is_true(native_count() > 0)
    assert.is_true(#lib_autocmd.registered({ group = GROUP }) > 0)
  end)

  it("teardown() removes every one of them, natively and from lib's records", function()
    autocmds.attach()
    assert.is_true(native_count() > 0)
    autocmds.teardown()
    assert.are.equal(0, native_count())
    assert.are.equal(0, #lib_autocmd.registered({ group = GROUP }))
  end)

  it("teardown() is idempotent", function()
    autocmds.attach()
    autocmds.teardown()
    autocmds.teardown()
    assert.are.equal(0, native_count())
  end)

  it("a second attach() after a teardown() registers again (no stale group id)", function()
    autocmds.attach()
    assert.is_true(native_count() > 0)
    autocmds.teardown()
    assert.are.equal(0, native_count())
  end)

  it("attach() puts the BufEnter features behind ONE autocmd, and a restart keeps it that way", function()
    -- Distinct ids, not rows: Neovim lists one row per pattern glob, and
    -- ft_pattern is three of them.
    ---@return integer
    local function bufenter_autocmds()
      -- Once the group is deleted the query itself errors; that is "none".
      local ok, list = pcall(vim.api.nvim_get_autocmds, { group = GROUP, event = "BufEnter" })
      local ids = {}
      for _, au in ipairs(ok and list or {}) do
        ids[au.id] = true
      end
      return vim.tbl_count(ids)
    end
    ---@return table<string, true>
    local function hub_owners()
      local out = {}
      for _, entry in ipairs(dispatcher.registry()) do
        if entry.name == "mdview_bufenter" and entry.attached then
          for _, h in ipairs(entry.handlers) do
            out[h.owner] = true
          end
        end
      end
      return out
    end

    for _ = 1, 2 do -- start, stop, start again
      autocmds.attach()
      assert.are.equal(1, bufenter_autocmds())
      local owners = hub_owners()
      assert.is_true(owners["mdview.bufenter"])
      assert.is_true(owners["mdview.buffer_switch"])
      assert.is_true(owners["mdview.breadcrumbs"])
      autocmds.teardown()
      assert.are.equal(0, bufenter_autocmds())
      assert.are.equal(0, vim.tbl_count(hub_owners()))
    end
  end)

  it("attach() keeps the tab bar current without an autocmd of its own on BufEnter", function()
    autocmds.attach()
    local events = {}
    for _, au in ipairs(vim.api.nvim_get_autocmds({ group = GROUP })) do
      if (au.desc or ""):find("tab bar", 1, true) then
        events[au.event] = true
      end
    end
    autocmds.teardown()
    for _, ev in ipairs(require("mdview.core.tab_bar").EVENTS) do
      assert.is_true(events[ev] == true, ev)
    end
    assert.is_nil(events.BufEnter)
  end)

  it("attach() follows 'modified' on a Neovim without BufModifiedSet (0.13)", function()
    local tab_bar = require("mdview.core.tab_bar")
    local exists, create, schedule = vim.fn.exists, vim.api.nvim_create_autocmd, tab_bar.schedule
    local scheduled = 0
    tab_bar.schedule = function()
      scheduled = scheduled + 1
    end
    -- Test doubles: this Neovim behaves like 0.13, which raises for the removed event.
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.fn.exists = function(name)
      if name == "##BufModifiedSet" then
        return 0
      end
      return exists(name)
    end
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.api.nvim_create_autocmd = function(event, opts)
      local events = type(event) == "table" and event or { event }
      assert(not vim.tbl_contains(events, "BufModifiedSet"), "Invalid 'event': 'BufModifiedSet'")
      return create(event, opts)
    end
    local ok, err = pcall(autocmds.attach)
    vim.fn.exists, vim.api.nvim_create_autocmd = exists, create
    scheduled = 0
    if ok then
      -- the event itself: OptionSet does not fire while Neovim is still starting, as it does here
      vim.api.nvim_exec_autocmds("OptionSet", { pattern = "modified" })
    end
    autocmds.teardown()
    tab_bar.schedule = schedule
    assert.is_true(ok, tostring(err))
    assert.is_true(scheduled > 0, "a change of 'modified' did not reach the bars")
  end)

  it("attach() follows :colorscheme for the cursor paragraph color, teardown() stops it", function()
    ---@return boolean
    local function has_paragraph_colorscheme()
      local ok, list = pcall(vim.api.nvim_get_autocmds, { group = GROUP, event = "ColorScheme" })
      for _, au in ipairs(ok and list or {}) do
        if (au.desc or ""):find("cursor paragraph", 1, true) then
          return true
        end
      end
      return false
    end
    autocmds.attach()
    assert.is_true(has_paragraph_colorscheme())
    autocmds.teardown()
    assert.is_false(has_paragraph_colorscheme())
  end)
end)
