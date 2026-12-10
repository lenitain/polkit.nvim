local assert = require("tests.assert")
local protocol = require("polkit.protocol")
local input = require("polkit.ui.input")
local render = require("polkit.ui.render")
local session = require("polkit.ui.session")

describe("input.read", function()
  local previous_buf
  local buf
  local renderer

  local function esc()
    return vim.api.nvim_replace_termcodes("<Esc>", true, false, true)
  end

  ---@param keys string
  local function feed(keys)
    vim.api.nvim_feedkeys(keys, "xt", false)
  end

  ---Bind the editor contract that the client installs on the UI buffer.
  ---@param buffer integer
  local function bind_write(buffer)
    vim.api.nvim_create_autocmd("BufWriteCmd", {
      buffer = buffer,
      callback = function()
        input.submit()
      end,
    })
    vim.api.nvim_buf_call(buffer, function()
      vim.cmd("cnoreabbrev <buffer> wq write")
    end)
  end

  before_each(function()
    previous_buf = vim.api.nvim_get_current_buf()
    buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_name(buf, "polkit://test/" .. buf)
    vim.bo[buf].buftype = "acwrite"
    vim.bo[buf].swapfile = false
    vim.bo[buf].undolevels = -1
    vim.api.nvim_set_current_buf(buf)
    bind_write(buf)
  end)

  after_each(function()
    input.cancel()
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
    bind_write(renderer.buf)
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

  it("submits typed characters with :wq", function()
    local value
    input.read("Password:", true, function(result)
      value = result
    end)

    feed("iabc")
    feed(esc() .. ":wq\r")

    assert.are.equal("abc", value)
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    assert.is_true(table.concat(lines, "\n"):find("abc", 1, true) == nil)
  end)

  it("submits typed characters with :w", function()
    local value
    input.read("Password:", true, function(result)
      value = result
    end)

    feed("iabc")
    feed(esc() .. ":w\r")

    assert.are.equal("abc", value)
  end)

  it("submits an empty response", function()
    local value = "sentinel"
    input.read("Password:", true, function(result)
      value = result
    end)

    feed(esc())
    feed(":wq\r")

    assert.are.equal("", value)
  end)

  it("does not submit on Enter", function()
    local submitted = false
    input.read("Password:", true, function()
      submitted = true
    end)

    feed("iabc\r")
    assert.are.equal(false, submitted)

    feed(esc() .. ":w\r")
    assert.are.equal(true, submitted)
  end)

  it("keeps Esc as a mode switch", function()
    local cancelled = false
    input.read("Password:", true, function(result)
      cancelled = result == nil
    end)

    feed("iabc")
    feed(esc())
    assert.are.equal("n", vim.api.nvim_get_mode().mode)
    assert.are.equal(false, cancelled)

    feed(esc())
    assert.are.equal(false, cancelled)

    input.cancel()
    assert.are.equal(true, cancelled)
  end)

  it("starts insert mode in the request buffer", function()
    renderer = render.new()
    bind_write(renderer.buf)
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

    feed("iabc")
    feed(esc() .. ":w\r")
    assert.are.equal("abc", value)
  end)

  it("puts the response below a prompt without a trailing space", function()
    local sent = start_prompt_session("Password:")

    feed("iabc")
    vim.wait(1000, function()
      return vim.api.nvim_get_current_line() == "abc"
    end)
    local prompt, input_line = cursor_lines()
    assert.are.equal("Password:", prompt)
    assert.are.equal("abc", input_line)

    feed(esc() .. ":w\r")
    assert.are.equal("abc", protocol.decode_secret(sent[#sent].value))
  end)

  it("trims the prompt label before rendering it", function()
    local sent = start_prompt_session("Password: ")

    feed("iabc")
    vim.wait(1000, function()
      return vim.api.nvim_get_current_line() == "abc"
    end)
    local prompt, input_line = cursor_lines()
    assert.are.equal("Password:", prompt)
    assert.are.equal("abc", input_line)

    feed(esc() .. ":w\r")
    assert.are.equal("abc", protocol.decode_secret(sent[#sent].value))
  end)

  it("rejects paste while the prompt is active", function()
    renderer = render.new()
    bind_write(renderer.buf)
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

    local keys = "i" .. vim.api.nvim_replace_termcodes("<C-L>", true, false, true) .. esc()
    feed(keys)

    assert.are.equal(false, pasted)
    local text = table.concat(vim.api.nvim_buf_get_lines(renderer.buf, 0, -1, false), "\n")
    assert.is_true(text:find("s3cret", 1, true) == nil)
  end)

  it("reads a second prompt after the first one is submitted", function()
    local first
    input.read("Password:", true, function(result)
      first = result
    end)
    feed("iabc")
    feed(esc() .. ":w\r")

    local second
    input.read("Password:", true, function(result)
      second = result
    end)
    feed("idef")
    feed(esc() .. ":wq\r")

    assert.are.equal("abc", first)
    assert.are.equal("def", second)
  end)

  it("does not submit when no prompt is active", function()
    assert.are.equal(false, input.submit())
  end)
end)
