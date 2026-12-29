---@module 'tests.nvim.mdview_bg_scripts_spec'
-- scripts/mdview-bg.ps1 and .sh: a headless Neovim that starts `:MDView standalone` and quits at once. The relay is
-- asked what it can do first, and that answer comes through the event loop: the `qa!` has to come after it. The real
-- command line of each script is run in a child Neovim; the relay, the probe and the spawn are stand-ins there.

---@diagnostic disable: undefined-global

local ROOT = vim.fs.normalize(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h:h"))

---@param name string
---@return string
local function script(name)
  return table.concat(vim.fn.readfile(ROOT .. "/scripts/" .. name), "\n")
end

--- The lib.nvim this suite runs with.
---@return string
local function lib_root()
  local module = debug.getinfo(require("lib.nvim.notify").create, "S").source:sub(2)
  return (vim.fs.normalize(module):gsub("/lua/lib/.*$", ""))
end

-- What stands in for the relay: the probe answers after a while, as a real process does, and the spawn is written down.
local STANDIN = [[
local out = %q
vim.system = function(_, _, on_exit)
  vim.defer_fn(function()
    on_exit({ code = 2, stdout = "", stderr = "  -watch string" })
  end, 200)
end
local detached = require("mdview.adapter.detached")
detached.spawn = function(_, args)
  vim.fn.writefile({ args[1], args[2], tostring(vim.tbl_contains(args, "--open=false")) }, out)
  return 4242
end
local server_args = require("mdview.adapter.server_args")
server_args.local_built_binary = function()
  return "/stand-in/mdview-server"
end
server_args.resolve_web_root = function()
  return "/stand-in/web", nil, "local"
end
server_args.warn_mismatch_once = function() end
]]

describe("scripts/mdview-bg", function()
  for _, name in ipairs({ "mdview-bg.ps1", "mdview-bg.sh" }) do
    it(name .. " quits only after the relay was started", function()
      local lua = script(name):match("lua (require%('mdview%.bindings%.usrcmds%.standalone'%)[^\"]+)\"")
      assert.is_truthy(lua, "the command of the script was not found")

      local dir = vim.fn.tempname()
      vim.fn.mkdir(dir, "p")
      local doc, out, standin = dir .. "/my notes.md", dir .. "/spawned", dir .. "/standin.lua"
      vim.fn.writefile({ "# notes" }, doc)
      vim.fn.writefile(vim.split(STANDIN:format(out), "\n"), standin)

      local res = vim
        .system({
          vim.v.progpath,
          "--headless",
          "-n",
          "-i",
          "NONE",
          "-u",
          ROOT .. "/scripts/minimal_init.lua",
          "-c",
          "luafile " .. vim.fn.fnameescape(standin),
          "-c",
          "lua " .. lua,
          "-c",
          "qa!",
        }, {
          text = true,
          env = {
            MDVIEW_PATH = ROOT,
            LIB_NVIM_PATH = lib_root(),
            MDVIEW_BG_FILE = doc,
            MDVIEW_BG_NO_BROWSER = "1",
          },
        })
        :wait(20000)
      local written = vim.fn.filereadable(out) == 1 and vim.fn.readfile(out) or nil
      vim.fn.delete(dir, "rf")

      assert(written, "Neovim quit before the relay was started: " .. (res.stderr or ""))
      assert.are.equal("--watch", written[1])
      assert.are.equal("my notes.md", vim.fs.basename(written[2]))
      assert.are.equal("true", written[3])
    end)
  end

  -- In a :terminal, $NVIM is the address of the Neovim around it, not a program.
  local PIPE = "\\\\.\\pipe\\nvim.4711.0"

  it("mdview-bg.ps1 starts nvim in a :terminal, and what $NVIM names elsewhere @spawn", function()
    if vim.fn.has("win32") ~= 1 then
      print("n/a  a Windows script")
      return
    end
    local line = script("mdview-bg.ps1"):match("\n(%$nvim = [^\n]+)")
    local function chosen(value)
      -- The one line as a command: no script file is run, whatever the execution policy says.
      local res = vim
        .system({ "powershell.exe", "-NoProfile", "-Command", line .. "; $nvim" }, { text = true, env = { NVIM = value } })
        :wait(20000)
      return vim.trim(res.stdout or "")
    end
    assert.are.equal("nvim", chosen(PIPE))
    assert.are.equal("C:\\tools\\nvim.exe", chosen("C:\\tools\\nvim.exe"))
  end)

  it("mdview-bg.sh starts nvim in a :terminal @spawn", function()
    local sh = vim.fn.exepath("sh")
    if sh == "" then
      print("n/a  no sh here")
      return
    end
    -- Neovim itself stands in for the relay: it knows no --watch, which is reported, and nothing is started.
    local res = vim
      .system({ sh, ROOT .. "/scripts/mdview-bg.sh", "--no-browser", ROOT .. "/README.md" }, {
        text = true,
        env = {
          NVIM = PIPE,
          PATH = vim.fs.dirname(vim.v.progpath) .. (vim.fn.has("win32") == 1 and ";" or ":") .. vim.env.PATH,
          LIB_NVIM_PATH = lib_root(),
          MDVIEW_STANDALONE_BIN = vim.v.progpath,
        },
      })
      :wait(20000)
    assert.is_truthy((res.stderr or ""):find("has no --watch support", 1, true), res.stderr)
  end)

  it("mdview-bg.ps1 is ASCII, which Windows PowerShell 5.1 needs of a file without a BOM", function()
    assert.is_nil(script("mdview-bg.ps1"):find("[\128-\255]"))
  end)
end)
