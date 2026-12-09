local assert = require("tests.assert")
local input = require("polkit.ui.input")

describe("input.read", function()
  local previous_buf
  local buf

  before_each(function()
    previous_buf = vim.api.nvim_get_current_buf()
    buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_set_current_buf(buf)
  end)

  after_each(function()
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
end)
