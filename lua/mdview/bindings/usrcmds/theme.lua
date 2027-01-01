---@module 'mdview.bindings.usrcmds.theme'
-- Action behind :MDView theme [name] — switch the preview theme at runtime.
--
-- Sets browser.theme in the shared config (so the next browser URL carries the
-- new ?theme=) and, if a session is running, tells the open tabs, which change
-- their stylesheet without a reload. With no tab open, or a client that cannot
-- do that yet (feature "live_settings"), it opens the preview anew: a fresh tab
-- in the "default" open_mode (the old tab can't be closed programmatically), the
-- isolated browser in "isolated" mode. Without a running session it just records
-- the choice for the next :MDView start.

local state = require("mdview.core.state")

local notify = require("lib.nvim.notify").create("").notify

local M = {}

-- Base theme names that ship with the client (must match THEME_URLS in
-- src/client/themes/theme.ts). A "-light" / "-dark" suffix may be appended to pin the
-- color scheme, so validation checks the base name only.
---@type string[]
M.known = { "github", "dark-dimmed", "plain", "tokyonight", "catppuccin" }

--- What completion offers; "nvim:<colorscheme>" is accepted too. (Not listed:
--- collecting every installed colorscheme would run at plugin setup.)
---@type string[]
M.completion = vim.list_extend({ "nvim" }, M.known)

---@param name string
---@return boolean
function M.is_known(name)
  if require("mdview.core.nvim_theme").parse(name) then
    return true
  end
  local base = name:match("^(.-)-light$") or name:match("^(.-)-dark$") or name
  for _, k in ipairs(M.known) do
    if k == base then
      return true
    end
  end
  return false
end

---@param name string
---@return nil
local function reopen(name)
  if require("mdview").open() == false then
    -- open() said why.
    notify("[mdview] theme set to " .. name .. " (applies to the next tab: :MDView open)", vim.log.levels.WARN)
  else
    notify("[mdview] theme set to " .. name .. " (re-opened preview)", vim.log.levels.INFO)
  end
end

--- Whether one of the connected tabs (`rooms`, nil: the relay did not say) is
--- the one the preview goes to.
---@param rooms string[]|nil
---@return boolean
local function tab_open(rooms)
  if not rooms then
    return false
  end
  if (require("mdview.config.browser").defaults.behavior or "reuse") ~= "reuse" then
    return #rooms > 0
  end
  return vim.tbl_contains(rooms, require("mdview.helper.target_key").resolve(0))
end

---@param name string|nil
function M.run(name)
  name = name and vim.trim(name) or ""
  if name == "" then
    local current = require("mdview.config.browser").defaults.theme
    notify(
      ("[mdview] current theme: %s (known: %s)"):format(tostring(current), table.concat(M.known, ", ")),
      vim.log.levels.INFO
    )
    return
  end

  if not M.is_known(name) then
    notify(
      ("[mdview] unknown theme %q — known: %s (optionally suffixed -light/-dark), nvim, nvim:<colorscheme>"):format(
        name,
        table.concat(M.known, ", ")
      ),
      vim.log.levels.WARN
    )
    return
  end

  -- Shared table with mdview.config.defaults.browser, so this is picked up
  -- by launcher.resolve_browser_url on the next open.
  require("mdview.config.browser").defaults.theme = name

  if state.get_server() and state.is_attached() then
    -- Re-open so the new theme applies now. Tab-preview mode has no
    -- browser theme, so only the browser path needs re-opening.
    if require("mdview.config").defaults.open_preview_tab then
      notify("[mdview] theme set to " .. name .. " (the tab preview has no theme)", vim.log.levels.INFO)
    elseif not require("mdview.core.features").available("live_settings") then
      reopen(name)
    else
      require("mdview.adapter.ws_client").tab_rooms(function(rooms)
        -- The answers of two quick changes can come in either order: only the
        -- one that still holds is shown.
        if not state.get_server() or require("mdview.config").defaults.browser.theme ~= name then
          return
        end
        local value = require("mdview.core.nvim_theme").url_value(name)
        if tab_open(rooms) and require("mdview.adapter.control").broadcast({ theme = value }) then
          notify("[mdview] theme set to " .. name, vim.log.levels.INFO)
        else
          reopen(name)
        end
      end)
    end
  else
    notify("[mdview] theme set to " .. name .. " (applies on next :MDView start)", vim.log.levels.INFO)
  end
end

return M
