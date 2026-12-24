---@module 'mdview.core.views'
-- Generated views mdview brings itself (`:MDView view <name>`):
--
--   tasks    the open tasks of tasks.nvim's vault, by area
--   testing  the last recorded test run of the working directory (testing.nvim)
--
-- Each is offered only when its plugin can be loaded. Both read stored data and
-- run nothing. Only titles, names and first failure lines go into the page,
-- escaped, so no text from a task or a test becomes Markdown (or a private
-- block's content an open one: bodies are never read).

local notify = require("lib.nvim.notify").create("").notify

local M = {}

---@class mdview.ViewSpec
---@field module string the plugin module it needs
---@field plugin string how messages name it
---@field render fun(ctx: table): string[]
---@field open_target fun(target: string, ctx: table): string|nil, integer|nil # file and line behind a link

--- Text from outside as plain Markdown text on one line.
---@param text any
---@return string
local function esc(text)
  local line = tostring(text or ""):gsub("[\r\n]+", " ")
  return (line:gsub("[\\`*_{}%[%]<>|#~]", "\\%0"))
end

---@param s string
---@return string
local function encode(s)
  return (s:gsub("[^%w%-%._/]", function(c)
    return ("%%%02X"):format(c:byte())
  end))
end

---@param s string
---@return string
local function decode(s)
  return (s:gsub("%%(%x%x)", function(hex)
    return string.char(tonumber(hex, 16))
  end))
end

--- Rows shown per area; a vault can hold well over a thousand open tasks.
local PER_AREA = 15

local STATUS_ORDER = { doing = 1, decision = 2, open = 3, blocked = 4, parked = 5 }

local function by_urgency(a, b)
  local sa, sb = STATUS_ORDER[a.status] or 9, STATUS_ORDER[b.status] or 9
  if sa ~= sb then
    return sa < sb
  end
  local pa, pb = tonumber(a.prio) or 9, tonumber(b.prio) or 9
  if pa ~= pb then
    return pa < pb
  end
  return tostring(a.title) < tostring(b.title)
end

---@type table<string, mdview.ViewSpec>
M.known = {
  tasks = {
    module = "tasks_nvim.scan",
    plugin = "tasks.nvim",
    render = function(ctx)
      local open, err = require("tasks_nvim.scan").open_tasks()
      if not open then
        return { "# Tasks", "", "tasks.nvim: " .. esc(err) }
      end
      local areas, names = {}, {}
      ctx.files = {}
      for _, task in ipairs(open) do
        if not areas[task.area] then
          areas[task.area] = {}
          names[#names + 1] = task.area
        end
        table.insert(areas[task.area], task)
        ctx.files[task.id] = task.path
      end
      table.sort(names)
      local out = { "# Tasks", "", ("%d open tasks in %d areas, %s"):format(#open, #names, os.date("%H:%M")) }
      if #names > 1 then
        vim.list_extend(out, { "", "| Area | Open |", "| --- | --- |" })
        for _, area in ipairs(names) do
          out[#out + 1] = ("| %s | %d |"):format(esc(area), #areas[area])
        end
      end
      for _, area in ipairs(names) do
        local list = areas[area]
        table.sort(list, by_urgency)
        vim.list_extend(out, { "", ("## %s (%d)"):format(esc(area), #list), "" })
        vim.list_extend(out, { "| Status | Prio | Task |", "| --- | --- | --- |" })
        for i = 1, math.min(#list, PER_AREA) do
          local task = list[i]
          out[#out + 1] = ("| %s | %s | [%s](task/%s) |"):format(
            esc(task.status),
            esc(task.prio or "-"),
            esc(task.title),
            encode(task.id)
          )
        end
        if #list > PER_AREA then
          vim.list_extend(out, { "", ("%d more."):format(#list - PER_AREA) })
        end
      end
      return out
    end,
    open_target = function(target, ctx)
      return ctx.files and ctx.files[decode(target:match("^task/(.+)$") or "")]
    end,
  },
  testing = {
    module = "testing.state",
    plugin = "testing.nvim",
    render = function(ctx)
      local state = require("testing.state")
      local st = state.load(ctx.root)
      local snap = state.snapshot(st)
      local out = { "# Last test run", "", esc(ctx.root) }
      if not snap.run then
        vim.list_extend(out, { "", "No run recorded yet (`:Testing run` records one)." })
        return out
      end
      local counts = {}
      for _, status in ipairs({ "pass", "fail", "error", "crash", "timeout", "skip", "xfail", "xpass" }) do
        local n = (snap.summary or {})[status] or 0
        if n > 0 then
          counts[#counts + 1] = ("%d %s"):format(n, status)
        end
      end
      vim.list_extend(out, {
        "",
        ("**%s**: %d of %d cases failed"):format(snap.failed > 0 and "Red" or "Green", snap.failed, snap.cases),
        "",
        ("%s run of %s: %s"):format(
          snap.partial and "Partial" or "Full",
          os.date("%Y-%m-%d %H:%M", snap.ts),
          table.concat(counts, ", ")
        ),
      })
      if snap.stale > 0 then
        vim.list_extend(out, { "", ("%d spec file(s) changed since their result was recorded."):format(snap.stale) })
      end
      local red = { fail = true, error = true, crash = true, timeout = true, xpass = true }
      ctx.places = {}
      local failed = 0
      for _, case in ipairs(st.cases) do
        if red[case.status] then
          if failed == 0 then
            vim.list_extend(out, { "", "## Failures", "" })
          end
          failed = failed + 1
          ctx.places[failed] = { file = case.file, line = case.line }
          out[#out + 1] = ("- [%s:%d](case/%d) **%s**: %s"):format(
            esc(case.file),
            case.line or 1,
            failed,
            esc(case.name or case.id),
            esc(case.message or case.status)
          )
        end
      end
      return out
    end,
    open_target = function(target, ctx)
      local place = ctx.places and ctx.places[tonumber(target:match("^case/(%d+)$"))]
      if place then
        local file = place.file
        if not (file:match("^/") or file:match("^%a:")) then
          file = ctx.root .. "/" .. file
        end
        return file, place.line
      end
    end,
  },
}

---@return string[]
function M.names()
  local out = vim.tbl_keys(M.known)
  table.sort(out)
  return out
end

---@param name string
---@return boolean
function M.available(name)
  local spec = M.known[name]
  return spec ~= nil and (pcall(require, spec.module))
end

--- Leave the view's own little split: a file opened from there would get its
--- three lines. The tallest other window of the tab takes it. Without events:
--- the preview follows the buffers that are entered, and the one shown there is
--- not what was clicked.
---@param view_buf integer|nil
---@return boolean left
local function leave_view_window(view_buf)
  if not view_buf or vim.api.nvim_get_current_buf() ~= view_buf then
    return false
  end
  local best, best_height = nil, 0
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    local height = vim.api.nvim_win_get_height(win)
    local floating = vim.api.nvim_win_get_config(win).relative ~= ""
    if not floating and vim.api.nvim_win_get_buf(win) ~= view_buf and height > best_height then
      best, best_height = win, height
    end
  end
  if not best then
    return false
  end
  vim.cmd(("noautocmd call nvim_set_current_win(%d)"):format(best))
  return true
end

--- Open a clicked link of the view in a window of this editor.
---@internal
---@param spec mdview.ViewSpec
---@param ctx table
---@param target string
function M._clicked(spec, ctx, target)
  local file, line = spec.open_target(target, ctx)
  if not file or vim.fn.filereadable(file) ~= 1 then
    return
  end
  if leave_view_window(ctx.buf) then
    vim.cmd("noautocmd split")
    local buf = vim.fn.bufadd(file)
    vim.bo[buf].buflisted = true
    vim.cmd.buffer(buf)
  else
    require("lib.nvim.buffer.open_literal")(file, { cmd = "split" })
  end
  if line then
    pcall(vim.api.nvim_win_set_cursor, 0, { line, 0 })
  end
end

--- Show view `name` in the preview. Its buffer opens in a split; `r` there
--- renders it again.
---@param name string
---@return boolean
function M.open(name)
  local spec = M.known[name]
  if not spec then
    notify(("[mdview] unknown view %q; known: %s"):format(name, table.concat(M.names(), ", ")), vim.log.levels.WARN)
    return false
  end
  if not M.available(name) then
    notify(("[mdview] view %s needs %s"):format(name, spec.plugin), vim.log.levels.WARN)
    return false
  end

  local room = ("mdview://view/%s.md"):format(name)
  local buf
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    local view = require("mdview.core.generated").get(b)
    if view and require("mdview.core.generated").name(b) == require("mdview.helper.normalize").path(room) then
      buf = b
    end
  end
  if buf then
    return require("mdview").open({ bufnr = buf }) ~= false
  end

  buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "hide"
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, {
    ("The %s view is shown in the browser."):format(name),
    "r  render it again",
  })
  vim.bo[buf].modifiable = false
  vim.cmd(("botright 3split | buffer %d"):format(buf))

  local ctx = { root = (vim.uv or vim.loop).cwd(), buf = buf }
  vim.keymap.set("n", "r", function()
    require("mdview").refresh(buf)
  end, { buffer = buf, desc = "mdview: render the view again" })

  return require("mdview").open({
    bufnr = buf,
    name = room,
    render = function()
      return spec.render(ctx)
    end,
    on_click = function(target)
      M._clicked(spec, ctx, target)
    end,
  }) ~= false
end

return M
