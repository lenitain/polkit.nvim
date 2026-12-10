local assert = require("tests.assert")
local protocol = require("polkit.protocol")
local input = require("polkit.ui.input")
local render = require("polkit.ui.render")
local session = require("polkit.ui.session")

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

  ---Start a session prompt on the real renderer and keyboard reader.
  ---@param prompt string
  ---@return table[]
  local function start_prompt_session(prompt)
    renderer = render.new()
    local sent = {}
    local instance = session.new({
      render = renderer,
      display = {},
      send = function(message)
        sent[#sent + 1] = message
      end,
      read_input = input.read,
      cancel = function() end,
      finish = function() end,
    })

    instance:handle({
      type = "auth_request",
      id = "1-1",
      action = { id = "org.freedesktop.policykit.exec", message = "Authentication is required" },
      details = {},
      identities = { { kind = "unix-user", uid = 1000, username = "lenitain" } },
      attempt = 1,
      max_attempts = 3,
      pending = 0,
    })
    instance:handle({ type = "prompt", id = "1-1", text = prompt, echo = true })

    return sent
  end

  ---@return string?
  ---@return string?
  local function cursor_lines()
    local line_number = vim.fn.line(".")
    local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
    return lines[line_number - 1], lines[line_number]
  end

  it("submits typed characters through the real mappings", function()
    local value
    input.read("Password:", true, function(result)
      value = result
    end)

    vim.api.nvim_feedkeys("iabc\r", "xt", false)

    assert.are.equal("abc", value)
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    assert.is_true(table.concat(lines, "\n"):find("abc", 1, true) == nil)
  end)

  it("cancels with q", function()
    local cancelled = false
    input.read("Password:", true, function(result)
      cancelled = result == nil
    end)

    vim.api.nvim_feedkeys("q", "xt", false)

    assert.is_true(cancelled)
  end)

  it("keeps Esc as a mode switch and cancels only through q", function()
    local cancelled = false
    input.read("Password:", true, function(result)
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
    local ok, err = pcall(input.read, "Password:", true, function(result)
      value = result
    end, function(prompt, text)
      renderer:set_input(prompt, text)
    end)
    assert.is_true(ok, tostring(err))

    vim.api.nvim_feedkeys("iabc\r", "xt", false)
    assert.are.equal("abc", value)
  end)

  it("puts the response below a prompt without a trailing space", function()
    local sent = start_prompt_session("Password:")

    vim.api.nvim_feedkeys("iabc", "xt", false)
    vim.wait(1000, function()
      return vim.api.nvim_get_current_line() == "abc"
    end)
    local prompt, input = cursor_lines()
    assert.are.equal("Password:", prompt)
    assert.are.equal("abc", input)

    vim.api.nvim_feedkeys("\r", "xt", false)
    assert.are.equal("abc", protocol.decode_secret(sent[#sent].value))
  end)

  it("trims the prompt label before rendering it", function()
    local sent = start_prompt_session("Password: ")

    vim.api.nvim_feedkeys("iabc", "xt", false)
    vim.wait(1000, function()
      return vim.api.nvim_get_current_line() == "abc"
    end)
    local prompt, input = cursor_lines()
    assert.are.equal("Password:", prompt)
    assert.are.equal("abc", input)

    vim.api.nvim_feedkeys("\r", "xt", false)
    assert.are.equal("abc", protocol.decode_secret(sent[#sent].value))
  end)

  it("rejects paste while the prompt is active", function()
    renderer = render.new()
    renderer:set_request({
      id = "1-1",
      action = { id = "org.freedesktop.policykit.exec" },
    })

    input.read("Password:", true, function() end, function(prompt, text)
      renderer:set_input(prompt, text)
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
