local assert = require("tests.assert")
local render = require("polkit.ui.render")
local secret = require("polkit.ui.secret")

describe("secret", function()
  local renderer
  local surface
  local state

  before_each(function()
    renderer = render.new()
    surface = renderer.surface
    surface:activate_input(true)
    state = secret.new(surface)
  end)

  after_each(function()
    if state then
      state:detach()
      state = nil
    end
    if renderer then
      renderer:close()
      renderer = nil
    end
  end)

  ---@param keys string
  local function feed(keys)
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(keys, true, false, true), "xt", false)
    vim.wait(80)
  end

  ---@return string
  local function line()
    return vim.api.nvim_buf_get_lines(surface.input_buf, 0, 1, false)[1] or ""
  end

  it("masks typed characters and keeps the real value", function()
    feed("iabc")
    assert.are.equal("abc", state:value())
    assert.are.equal("***", line())
  end)

  it("masks multibyte characters once each", function()
    feed("i你好")
    assert.are.equal("你好", state:value())
    assert.are.equal("**", line())
  end)

  it("inserts a tab as one secret character", function()
    feed("i" .. vim.api.nvim_replace_termcodes("<Tab>", true, false, true))
    assert.are.equal("\t", state:value())
    assert.are.equal("*", line())
  end)

  it("deletes at the cursor with x", function()
    feed("iabc")
    feed("<Esc>")
    feed("0x")
    assert.are.equal("bc", state:value())
    assert.are.equal("**", line())
  end)

  it("deletes in the middle with D", function()
    feed("iabc")
    feed("<Esc>")
    feed("0lD")
    assert.are.equal("a", state:value())
    assert.are.equal("*", line())
  end)

  it("clears the value with dd", function()
    feed("iabc")
    feed("<Esc>")
    feed("dd")
    assert.are.equal("", state:value())
    assert.are.equal("", line())
  end)

  it("masks non-typed insertion and keeps it as the value", function()
    vim.api.nvim_buf_set_lines(surface.input_buf, 0, -1, false, { "s3cret" })
    vim.wait(200, function()
      return line() == "******"
    end)
    assert.are.equal("s3cret", state:value())
    assert.are.equal("******", line())
  end)

  it("replaces the value with :s", function()
    feed("iabc")
    feed("<Esc>")
    feed(":s/.*/ZZ/\r")
    assert.are.equal("ZZ", state:value())
    assert.are.equal("**", line())
  end)

  it("undoes and redoes the whole typed run", function()
    feed("iabc")
    assert.are.equal("abc", state:value())
    state:undo()
    assert.are.equal("", state:value())
    assert.are.equal("", line())
    state:redo()
    assert.are.equal("abc", state:value())
    assert.are.equal("***", line())
  end)

  it("repeats the last insert at the cursor", function()
    feed("iabc")
    state:repeat_last()
    assert.are.equal("ababcc", state:value())
    assert.are.equal("******", line())
  end)

  it("reverts a line-adding change", function()
    feed("iabc")
    feed("<Esc>")
    vim.api.nvim_buf_set_lines(surface.input_buf, 0, -1, false, { "***", "extra" })
    vim.wait(200, function()
      return line() == "***"
    end)
    assert.are.equal("abc", state:value())
    assert.are.equal("***", line())
  end)
end)
