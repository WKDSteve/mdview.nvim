---@module 'tests.nvim.nvim_theme_spec'
-- `theme = "nvim"` / "nvim:<name>": the colors come from the highlight groups,
-- another colorscheme is read without switching the editor's, and the value
-- reaches the preview URL.

---@diagnostic disable: undefined-global

local nvim_theme = require("mdview.core.nvim_theme")

local function colors(value)
  local out = vim.split(value, "_")
  table.remove(out, 1)
  return out
end

describe("nvim theme", function()
  local normal

  before_each(function()
    normal = vim.api.nvim_get_hl(0, { name = "Normal" })
    nvim_theme._reset_cache()
  end)
  after_each(function()
    vim.api.nvim_set_hl(0, "Normal", normal)
  end)

  it("takes foreground and background from Normal", function()
    vim.api.nvim_set_hl(0, "Normal", { fg = 0x112233, bg = 0xaabbcc })
    local got = colors(nvim_theme.resolve("nvim"))
    assert.are.equal(11, #got)
    assert.are.equal("112233", got[1])
    assert.are.equal("aabbcc", got[2])
  end)

  it("leaves the shipped themes alone", function()
    assert.are.equal("github-dark", nvim_theme.resolve("github-dark"))
    assert.is_false((nvim_theme.parse("nvim:../x")))
  end)

  it("@spawn reads another colorscheme without switching to it", function()
    vim.api.nvim_set_hl(0, "Normal", { fg = 0x112233, bg = 0xaabbcc })
    local before = vim.g.colors_name
    local value, err = nvim_theme.resolve("nvim:desert")
    assert.is_nil(err)
    assert.are_not.equal("aabbcc", colors(value)[2])
    assert.are.equal(before, vim.g.colors_name)
    assert.are.equal(0xaabbcc, vim.api.nvim_get_hl(0, { name = "Normal" }).bg)
  end)

  it("@spawn falls back to github for a colorscheme that is not there", function()
    local value, err = nvim_theme.resolve("nvim:no-such-scheme")
    assert.are.equal("github", value)
    assert.is_truthy(err:find("no-such-scheme", 1, true))
  end)

  it("puts the palette into the preview URL", function()
    local state = require("mdview.core.state")
    local browser = require("mdview.config.browser").defaults
    local old_theme, old_token = browser.theme, state.get_token()
    browser.theme = "nvim"
    state.set_token("tok")
    local url = require("mdview.bindings.usrcmds.start.server.launcher").resolve_browser_url({ key = "C:/x.md" })
    browser.theme = old_theme
    state.set_token(old_token)
    assert.is_truthy(url:find("&theme=nvim_%x%x%x%x%x%x_"), url)
  end)
end)
