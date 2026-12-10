local assert = require("tests.assert")
local input = require("polkit.ui.input")
local render = require("polkit.ui.render")

describe("input.read", function()
  local previous_buf
  local buf
  local renderer

  before_each(function()
    previous_buf = vim.api.nvim_get_current_buf()
    buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_set_current_buf(buf)
  end)

  after_each(function()
    if renderer then
      renderer:close()
      renderer = nil
    end
    pcall(vim.api.nvim_del_augroup_by_name, "polkit_input")
    if vim.api.nvim_buf_is_valid(buf) then
      vim.api.nvim_buf_delete(buf, { force = true })
    end
    if vim.api.nvim_buf_is_valid(previous_buf) then
      vim.api.nvim_set_current_buf(previous_buf)
    end
  end)

  it("submits typed characters through the real mappings", function()
    local value
    input.read("Password: ", true, function(result)
      value = result
    end)

    vim.api.nvim_feedkeys("iabc\r", "xt", false)

    assert.are.equal("abc", value)
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    assert.is_true(table.concat(lines, "\n"):find("abc", 1, true) == nil)
  end)

  it("cancels with q", function()
    local cancelled = false
    input.read("Password: ", true, function(result)
      cancelled = result == nil
    end)

    vim.api.nvim_feedkeys("q", "xt", false)

    assert.is_true(cancelled)
  end)

  it("keeps Esc as a mode switch and cancels only through q", function()
    local cancelled = false
    input.read("Password: ", true, function(result)
      cancelled = result == nil
    end)

    local esc = vim.api.nvim_replace_termcodes("<Esc>", true, false, true)
    vim.api.nvim_feedkeys("iabc", "xt", false)
    vim.api.nvim_feedkeys(esc, "xt", false)
    assert.are.equal("n", vim.api.nvim_get_mode().mode)
    assert.are.equal(false, cancelled)

    vim.api.nvim_feedkeys(esc, "xt", false)
    assert.are.equal(false, cancelled)

    vim.api.nvim_feedkeys("q", "xt", false)
    assert.are.equal(true, cancelled)
  end)

  it("starts insert mode in the request buffer", function()
    renderer = render.new()
    renderer:set_request({
      id = "1-1",
      action = { id = "org.freedesktop.policykit.exec" },
    })

    local value
    local ok, err = pcall(input.read, "Password: ", true, function(result)
      value = result
    end, function(text)
      renderer:set_input(text)
    end)
    assert.is_true(ok, tostring(err))

    vim.api.nvim_feedkeys("iabc\r", "xt", false)
    assert.are.equal("abc", value)
  end)

  it("rejects paste while the prompt is active", function()
    renderer = render.new()
    renderer:set_request({
      id = "1-1",
      action = { id = "org.freedesktop.policykit.exec" },
    })

    input.read("Password: ", true, function() end, function(text)
      renderer:set_input(text)
    end)

    local pasted
    vim.keymap.set("i", "<C-L>", function()
      pasted = pcall(vim.api.nvim_paste, "s3cret", true, -1)
    end, { buffer = renderer.buf })

    local keys = "i"
      .. vim.api.nvim_replace_termcodes("<C-L>", true, false, true)
      .. vim.api.nvim_replace_termcodes("<Esc>", true, false, true)
      .. "q"
    vim.api.nvim_feedkeys(keys, "xt", false)

    assert.are.equal(false, pasted)
    local text = table.concat(vim.api.nvim_buf_get_lines(renderer.buf, 0, -1, false), "\n")
    assert.is_true(text:find("s3cret", 1, true) == nil)
  end)
end)
