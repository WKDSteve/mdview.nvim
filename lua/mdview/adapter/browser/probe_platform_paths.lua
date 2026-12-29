---@module 'mdview.adapter.browser.probe_platform_paths'
--- The common install locations of the browsers mdview knows, per platform. On Windows a browser is hardly ever on the
--- PATH, so this is how it is found there.

local fn = vim.fn

--- The other names of a browser.
local ALIASES = { ["google-chrome"] = "chrome", ["microsoft-edge"] = "msedge", edge = "msedge" }

--- In the order they are tried.
local ORDER = { "chrome", "chromium", "msedge", "firefox" }

local WINDOWS = {
  chrome = "\\Google\\Chrome\\Application\\chrome.exe",
  chromium = "\\Chromium\\Application\\chrome.exe",
  msedge = "\\Microsoft\\Edge\\Application\\msedge.exe",
  firefox = "\\Mozilla Firefox\\firefox.exe",
}

local MAC = {
  chrome = { "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" },
  chromium = { "/Applications/Chromium.app/Contents/MacOS/Chromium" },
  msedge = { "/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge" },
  firefox = { "/Applications/Firefox.app/Contents/MacOS/firefox" },
}

local UNIX = {
  chrome = { "/usr/bin/google-chrome", "/usr/bin/google-chrome-stable" },
  chromium = { "/usr/bin/chromium-browser", "/usr/bin/chromium" },
  msedge = { "/usr/bin/microsoft-edge", "/usr/bin/microsoft-edge-stable" },
  firefox = { "/usr/bin/firefox" },
}

---@param family string
---@return string[]
local function paths_of(family)
  if fn.has("win32") == 1 then
    local paths = {}
    -- Each looked up on its own: a missing one (Git Bash passes no PROGRAMFILES(X86) on) must not drop the others.
    for _, var in ipairs({ "PROGRAMFILES", "PROGRAMFILES(X86)", "LOCALAPPDATA" }) do
      local base = os.getenv(var)
      if base then
        paths[#paths + 1] = base .. WINDOWS[family]
      end
    end
    return paths
  end
  return (fn.has("mac") == 1 and MAC or UNIX)[family]
end

---@param browser? string  only the locations of this browser ("chrome", "msedge", "edge", "firefox", ...); an unknown name has none
---@return string[] paths
return function(browser)
  if browser then
    local family = ALIASES[browser:lower()] or browser:lower()
    return WINDOWS[family] and paths_of(family) or {}
  end
  local all = {}
  for _, family in ipairs(ORDER) do
    vim.list_extend(all, paths_of(family))
  end
  return all
end
