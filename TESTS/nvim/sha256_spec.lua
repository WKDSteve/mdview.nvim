---@module 'tests.nvim.sha256_spec'
-- mdview.helper.sha256: the checksum of downloaded bytes, also on Neovim 0.11, whose `vim.fn.sha256` refuses a string
-- with a NUL byte. The expected sums are fixed (FIPS 180-4 examples, and `sha256sum`), or `vim.fn.sha256` where it can.

---@diagnostic disable: undefined-global

local sha256 = require("mdview.helper.sha256")

describe("mdview.helper.sha256", function()
  it("computes the published examples", function()
    for text, sum in pairs({
      [""] = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
      abc = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
      abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq = "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1",
      [("a"):rep(1000000)] = "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0",
      ["a\0b"] = "59b271ae1bbcb1d31d41929817f4b16fb439eb4f31520b5ad1d5ce98920a7138",
    }) do
      assert.equals(sum, sha256.pure(text))
      assert.equals(sum, sha256.hex(text))
    end
  end)

  it("agrees with Neovim at every length around the block borders, with every byte but NUL", function()
    local bytes = {}
    for i = 1, 200 do
      bytes[i] = string.char(i * 37 % 255 + 1)
    end
    local text = table.concat(bytes)
    for len = 0, #text do
      local part = text:sub(1, len)
      assert.equals(vim.fn.sha256(part), sha256.pure(part))
    end
  end)

  it("takes the plain way when Neovim refuses the text (0.11: a NUL makes it a Blob)", function()
    local orig = vim.fn.sha256
    vim.fn.sha256 = function()
      error("Vim:E976: Using a Blob as a String", 0)
    end
    local ok, sum = pcall(sha256.hex, "a\0b")
    vim.fn.sha256 = orig
    assert.is_true(ok, sum)
    assert.equals("59b271ae1bbcb1d31d41929817f4b16fb439eb4f31520b5ad1d5ce98920a7138", sum)
  end)
end)
