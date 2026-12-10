local assert = require("tests.assert")
local protocol = require("polkit.protocol")
local input = require("polkit.ui.input")
local render = require("polkit.ui.render")
local session = require("polkit.ui.session")

describe("input.read", function()
  local previous_buf
  local renderer

  local function esc()
    return vim.api.nvim_replace_termcodes("<Esc>", true, false, true)
  end

  ---@param keys string
  local function feed(keys)
    vim.api.nvim_feedkeys(keys, "xt", false)
    vim.wait(80)
  end

  ---Bind the editor contract that the client installs on both surfaces.
  ---@param instance polkit.Renderer
  local function bind_write(instance)
    for _, buf in ipairs({ instance.surface.info_buf, instance.surface.input_buf }) do
      vim.api.nvim_create_autocmd("BufWriteCmd", {
        buffer = buf,
        callback = function()
          input.submit()
        end,
      })
      vim.api.nvim_buf_call(buf, function()
        vim.cmd("cnoreabbrev <buffer> wq write")
        vim.cmd("cnoreabbrev <buffer> q q!")
      end)
    end
  end

  before_each(function()
    previous_buf = vim.api.nvim_get_current_buf()
    renderer = nil
  end)

  after_each(function()
    input.abort()
    if renderer then
      renderer:close()
      renderer = nil
    end
    if vim.api.nvim_buf_is_valid(previous_buf) then
      pcall(vim.api.nvim_win_set_buf, 0, previous_buf)
      pcall(vim.api.nvim_buf_delete, previous_buf, { force = true })
    end
  end)

  ---Start a session prompt on the real renderer and keyboard reader.
  ---@param prompt string
  ---@return table[]
  local function start_prompt_session(prompt)
    renderer = render.new()
    bind_write(renderer)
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

  ---@param instance polkit.Renderer
  ---@return string
  local function info_text(instance)
    local surface = instance.surface
    return table.concat(vim.api.nvim_buf_get_lines(surface.info_buf, 0, -1, false), "\n")
  end

  ---@param instance polkit.Renderer
  ---@return string
  local function input_text(instance)
    local surface = instance.surface
    return vim.api.nvim_buf_get_lines(surface.input_buf, 0, 1, false)[1] or ""
  end

  it("submits typed characters with :wq", function()
    local value
    renderer = render.new()
    bind_write(renderer)
    input.read(renderer, "Password:", true, function(result)
      value = result
    end)

    feed("iabc")
    feed(esc() .. ":wq\r")

    assert.are.equal("abc", value)
    assert.is_true(input_text(renderer):find("abc", 1, true) == nil)
  end)

  it("submits typed characters with :w", function()
    local value
    renderer = render.new()
    bind_write(renderer)
    input.read(renderer, "Password:", true, function(result)
      value = result
    end)

    feed("iabc")
    feed(esc() .. ":w\r")

    assert.are.equal("abc", value)
  end)

  it("submits an empty response", function()
    local value = "sentinel"
    renderer = render.new()
    bind_write(renderer)
    input.read(renderer, "Password:", true, function(result)
      value = result
    end)

    feed(esc())
    feed(":wq\r")

    assert.are.equal("", value)
  end)

  it("does not submit on Enter", function()
    local submitted = false
    renderer = render.new()
    bind_write(renderer)
    input.read(renderer, "Password:", true, function()
      submitted = true
    end)

    feed("i" .. vim.api.nvim_replace_termcodes("<CR>", true, false, true))
    assert.are.equal(false, submitted)

    feed(esc() .. ":w\r")
    assert.are.equal(true, submitted)
  end)

  it("keeps Esc as a mode switch", function()
    local cancelled = false
    renderer = render.new()
    bind_write(renderer)
    input.read(renderer, "Password:", true, function(result)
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

  it("starts on the response buffer", function()
    renderer = render.new()
    bind_write(renderer)
    renderer:set_request({
      id = "1-1",
      action = { id = "org.freedesktop.policykit.exec" },
    })

    local value
    local ok, err = pcall(input.read, renderer, "Password:", true, function(result)
      value = result
    end)
    assert.is_true(ok, tostring(err))

    assert.are.equal(renderer.surface.input_buf, vim.api.nvim_get_current_buf())

    feed("iabc")
    feed(esc() .. ":w\r")
    assert.are.equal("abc", value)
  end)

  it("renders the prompt on the information surface", function()
    local sent = start_prompt_session("Password:")

    feed("iabc")
    vim.wait(1000, function()
      return input_text(renderer) == "abc"
    end)
    assert.is_true(info_text(renderer):find("Password:", 1, true) ~= nil)
    assert.is_true(info_text(renderer):find("Password: ", 1, true) == nil)
    assert.are.equal("abc", input_text(renderer))

    feed(esc() .. ":w\r")
    assert.are.equal("abc", protocol.decode_secret(sent[#sent].value))
  end)

  it("trims the prompt label before rendering it", function()
    local sent = start_prompt_session("Password: ")

    feed("iabc")
    vim.wait(1000, function()
      return input_text(renderer) == "abc"
    end)
    assert.is_true(info_text(renderer):find("Password:", 1, true) ~= nil)
    assert.is_true(info_text(renderer):find("Password: ", 1, true) == nil)

    feed(esc() .. ":w\r")
    assert.are.equal("abc", protocol.decode_secret(sent[#sent].value))
  end)

  it("masks non-typed insertion through the buffer change sync", function()
    renderer = render.new()
    bind_write(renderer)
    local value
    input.read(renderer, "Password:", true, function(result)
      value = result
    end)

    feed("i")
    vim.api.nvim_buf_set_lines(renderer.surface.input_buf, 0, -1, false, { "s3cret" })
    vim.wait(200, function()
      return input_text(renderer) == "******"
    end)
    assert.are.equal("******", input_text(renderer))

    feed(esc() .. ":w\r")
    assert.are.equal("s3cret", value)
  end)

  it("does not record typed secret input into a macro register", function()
    local value
    renderer = render.new()
    bind_write(renderer)
    input.read(renderer, "Password:", true, function(result)
      value = result
    end)

    feed("qa")
    feed("iabc")
    feed(esc() .. ":w\r")

    assert.are.equal("abc", value)
    assert.is_true(vim.fn.getreg("a"):find("abc", 1, true) == nil)
  end)

  it("reads a second prompt after the first one is submitted", function()
    local first
    renderer = render.new()
    bind_write(renderer)
    input.read(renderer, "Password:", true, function(result)
      first = result
    end)
    feed("iabc")
    feed(esc() .. ":w\r")

    local second
    input.read(renderer, "Password:", true, function(result)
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
