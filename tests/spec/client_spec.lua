local assert = require("tests.assert")
local client = require("polkit.ui.client")
local config = require("polkit.config")
local input = require("polkit.ui.input")
local protocol = require("polkit.protocol")

local uv = vim.uv or vim.loop

---@param path string
---@param on_message fun(message: table, peer: table)
local function start_daemon(path, on_message)
  local server = uv.new_pipe(false)
  if not server then
    error("cannot create a fake daemon pipe")
  end
  if not server:bind(path) then
    error("cannot bind the fake daemon socket")
  end

  local daemon = {
    server = server,
    peers = {},
    messages = {},
  }

  server:listen(1, function(err)
    if err then
      return
    end

    local peer = uv.new_pipe(false)
    table.insert(daemon.peers, peer)
    server:accept(peer)

    local buffer = ""
    peer:read_start(function(read_err, data)
      if read_err or not data then
        return
      end

      buffer = buffer .. data
      while true do
        local newline = buffer:find("\n", 1, true)
        if not newline then
          break
        end
        local line = buffer:sub(1, newline - 1)
        buffer = buffer:sub(newline + 1)
        if line ~= "" then
          local message = protocol.decode(line)
          table.insert(daemon.messages, message)
          on_message(message, peer)
        end
      end
    end)
  end)

  function daemon:stop()
    for _, peer in ipairs(self.peers) do
      pcall(function()
        peer:read_stop()
      end)
      pcall(function()
        peer:close()
      end)
    end
    pcall(function()
      self.server:close()
    end)
    pcall(uv.fs_unlink, path)
  end

  return daemon
end

---@param messages table[]
---@param kind string
---@return table?
local function find_message(messages, kind)
  for _, message in ipairs(messages) do
    if message.type == kind then
      return message
    end
  end
end

---@param messages table[]
---@param kind string
---@return integer
local function count_messages(messages, kind)
  local count = 0
  for _, message in ipairs(messages) do
    if message.type == kind then
      count = count + 1
    end
  end
  return count
end

---Return the text of the read-only request surface.
---@return string
local function request_text()
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if
      vim.api.nvim_buf_is_valid(buf)
      and vim.api.nvim_buf_get_name(buf):find("polkit://request/", 1, true) == 1
    then
      return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
    end
  end
  return ""
end

---@param messages table[]
---@param kind string
---@return table
local function get_message(messages, kind)
  local message = find_message(messages, kind)
  if not message then
    error("missing " .. kind .. " message", 2)
  end
  return message
end

describe("client", function()
  local daemon

  after_each(function()
    if daemon then
      daemon:stop()
      daemon = nil
    end
    config.setup()
  end)

  it("completes one authentication exchange", function()
    local path = vim.fn.tempname() .. ".sock"
    daemon = start_daemon(path, function(message, peer)
      local function reply(payload)
        peer:write(protocol.encode(payload) .. "\n")
      end

      if message.type == "hello" then
        reply({
          type = "auth_request",
          id = "1-1",
          action = { id = "org.example.test", message = "Test" },
          details = { ["polkit.caller-pid"] = "1234" },
          identities = { { kind = "unix-user", uid = 1000, username = "lenitain" } },
          attempt = 1,
          max_attempts = 3,
          pending = 0,
        })
      elseif message.type == "select_identity" then
        reply({ type = "prompt", id = "1-1", text = "Password:", echo = false })
      elseif message.type == "respond" then
        reply({ type = "done", id = "1-1", result = "success", message = nil })
      end
    end)

    local prompts = {}
    local running = client.run({
      socket_path = path,
      exit = false,
      read_input = function(_, prompt, secret, on_done)
        table.insert(prompts, { prompt = prompt, secret = secret })
        on_done("hunter2")
      end,
    })
    assert.is_true(running)

    assert.is_true(
      vim.wait(3000, function()
        return find_message(daemon.messages, "respond") ~= nil
      end),
      "client did not answer the prompt"
    )

    local hello = get_message(daemon.messages, "hello")
    assert.are.equal(1, hello.version)
    assert.are.equal("per_request", hello.mode)

    local selected = get_message(daemon.messages, "select_identity")
    assert.are.equal(1000, selected.uid)

    local responded = get_message(daemon.messages, "respond")
    assert.are.equal("hunter2", protocol.decode_secret(responded.value))

    assert.are.same({ { prompt = "Password:", secret = true } }, prompts)

    vim.wait(500, function()
      return vim.bo.filetype ~= "polkit"
    end)
  end)

  it("retries after a PAM failure", function()
    local path = vim.fn.tempname() .. ".sock"
    local buffers = {}
    local prompts = {}
    local answers = { "wrong", "hunter2" }
    local answer_index = 0

    daemon = start_daemon(path, function(message, peer)
      local function reply(payload)
        peer:write(protocol.encode(payload) .. "\n")
      end

      if message.type == "hello" then
        reply({
          type = "auth_request",
          id = "1-1",
          action = { id = "org.example.test", message = "Test" },
          details = {},
          identities = { { kind = "unix-user", uid = 1000, username = "lenitain" } },
          attempt = 1,
          max_attempts = 3,
          pending = 0,
        })
      elseif message.type == "select_identity" then
        reply({
          type = "prompt",
          id = "1-1",
          text = "Password:",
          echo = false,
          attempt = 1,
          max_attempts = 3,
        })
      elseif message.type == "respond" then
        if count_messages(daemon.messages, "respond") == 1 then
          reply({
            type = "error",
            id = "1-1",
            text = "Authentication failure",
            attempt = 2,
            max_attempts = 3,
          })
          reply({
            type = "prompt",
            id = "1-1",
            text = "Password:",
            echo = false,
            attempt = 2,
            max_attempts = 3,
          })
        else
          reply({ type = "done", id = "1-1", result = "success", message = nil })
        end
      end
    end)

    local running = client.run({
      socket_path = path,
      exit = false,
      read_input = function(_, prompt, _, on_done)
        answer_index = answer_index + 1
        prompts[answer_index] = prompt
        buffers[answer_index] = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
        on_done(answers[answer_index])
      end,
    })
    assert.is_true(running)

    assert.is_true(
      vim.wait(3000, function()
        return count_messages(daemon.messages, "respond") == 2
      end),
      "client did not retry the prompt"
    )

    assert.are.same({ "Password:", "Password:" }, prompts)
    assert.is_true(buffers[2]:find("Authentication failure", 1, true) ~= nil)
    assert.is_true(buffers[2]:find("Attempt 2/3", 1, true) ~= nil)
    assert.are.equal(2, count_messages(daemon.messages, "respond"))

    assert.is_true(vim.wait(3000, function()
      return vim.bo.filetype ~= "polkit"
    end))
  end)

  it("sends cancel when the prompt is dismissed", function()
    local path = vim.fn.tempname() .. ".sock"

    daemon = start_daemon(path, function(message, peer)
      local function reply(payload)
        peer:write(protocol.encode(payload) .. "\n")
      end

      if message.type == "hello" then
        reply({
          type = "auth_request",
          id = "1-1",
          action = { id = "org.example.test", message = "Test" },
          details = {},
          identities = { { kind = "unix-user", uid = 1000, username = "lenitain" } },
          attempt = 1,
          max_attempts = 3,
          pending = 0,
        })
      elseif message.type == "select_identity" then
        reply({ type = "prompt", id = "1-1", text = "Password:", echo = false })
      end
    end)

    local running = client.run({
      socket_path = path,
      exit = false,
      read_input = function(_, _, _, on_done)
        on_done(nil)
      end,
    })
    assert.is_true(running)

    assert.is_true(
      vim.wait(3000, function()
        return count_messages(daemon.messages, "cancel") == 1
      end),
      "client did not send cancel"
    )
    assert.are.equal("1-1", get_message(daemon.messages, "cancel").id)
    assert.are.equal(0, count_messages(daemon.messages, "respond"))

    assert.is_true(vim.wait(3000, function()
      return vim.bo.filetype ~= "polkit"
    end))
  end)

  it("submits with :wq and cancels through QuitPre while running PAM", function()
    local path = vim.fn.tempname() .. ".sock"

    daemon = start_daemon(path, function(message, peer)
      local function reply(payload)
        peer:write(protocol.encode(payload) .. "\n")
      end

      if message.type == "hello" then
        reply({
          type = "auth_request",
          id = "1-1",
          action = { id = "org.example.test", message = "Test" },
          details = {},
          identities = { { kind = "unix-user", uid = 1000, username = "lenitain" } },
          attempt = 1,
          max_attempts = 3,
          pending = 0,
        })
      elseif message.type == "select_identity" then
        reply({ type = "prompt", id = "1-1", text = "Password:", echo = false })
      elseif message.type == "cancel" then
        reply({ type = "done", id = "1-1", result = "cancelled", message = "cancelled" })
      end
    end)

    local running = client.run({
      socket_path = path,
      exit = false,
      read_input = input.read,
    })
    assert.is_true(running)

    assert.is_true(
      vim.wait(3000, function()
        return request_text():find("Password:", 1, true) ~= nil
      end),
      "client did not show the prompt"
    )

    local esc = vim.api.nvim_replace_termcodes("<Esc>", true, false, true)
    vim.api.nvim_feedkeys(esc, "xt", false)
    vim.api.nvim_feedkeys("ibad", "xt", false)
    vim.api.nvim_feedkeys(esc, "xt", false)
    vim.api.nvim_feedkeys(":wq\r", "xt", false)
    assert.is_true(
      vim.wait(3000, function()
        return count_messages(daemon.messages, "respond") == 1
      end),
      "client did not answer the prompt"
    )

    vim.api.nvim_exec_autocmds("QuitPre", { buffer = vim.api.nvim_get_current_buf() })
    assert.is_true(
      vim.wait(3000, function()
        return count_messages(daemon.messages, "cancel") == 1
      end),
      "QuitPre did not cancel the pending request"
    )

    assert.are.equal(1, count_messages(daemon.messages, "respond"))
    assert.are.equal("1-1", get_message(daemon.messages, "cancel").id)

    assert.is_true(vim.wait(3000, function()
      return vim.bo.filetype ~= "polkit"
    end))
  end)

  it("ends without selecting when no identities are offered", function()
    local path = vim.fn.tempname() .. ".sock"
    local input_called = false

    daemon = start_daemon(path, function(message, peer)
      if message.type == "hello" then
        peer:write(protocol.encode({
          type = "auth_request",
          id = "1-1",
          action = { id = "org.example.test", message = "Test" },
          details = {},
          identities = {},
          attempt = 1,
          max_attempts = 3,
          pending = 0,
        }) .. "\n")
      end
    end)

    local running = client.run({
      socket_path = path,
      exit = false,
      read_input = function()
        input_called = true
        return nil
      end,
    })
    assert.is_true(running)

    assert.is_true(
      vim.wait(3000, function()
        return vim.bo.filetype ~= "polkit"
      end),
      "client did not close"
    )
    assert.are.equal(false, input_called)
    assert.is_nil(find_message(daemon.messages, "select_identity"))
  end)

  it("ends on an invalid daemon message", function()
    local path = vim.fn.tempname() .. ".sock"
    local input_called = false
    local done_events = {}
    config.setup({
      hooks = {
        on_done = function(result, message)
          table.insert(done_events, { result, message })
        end,
      },
    })

    daemon = start_daemon(path, function(message, peer)
      if message.type == "hello" then
        peer:write(protocol.encode({
          type = "auth_request",
          id = "1-1",
          identities = "nope",
        }) .. "\n")
      end
    end)

    local running = client.run({
      socket_path = path,
      exit = false,
      read_input = function()
        input_called = true
        return nil
      end,
    })
    assert.is_true(running)

    assert.is_true(
      vim.wait(3000, function()
        return vim.bo.filetype ~= "polkit"
      end),
      "client did not close"
    )
    assert.are.equal(false, input_called)
    assert.is_nil(find_message(daemon.messages, "select_identity"))
    assert.are.equal("error", done_events[1][1])
    assert.is_true(done_events[1][2]:find("invalid daemon message", 1, true) ~= nil)
  end)

  it("ends on malformed daemon JSON", function()
    local path = vim.fn.tempname() .. ".sock"
    local input_called = false
    local done_events = {}
    config.setup({
      hooks = {
        on_done = function(result, message)
          table.insert(done_events, { result, message })
        end,
      },
    })

    daemon = start_daemon(path, function(message, peer)
      if message.type == "hello" then
        peer:write("{not json\n")
      end
    end)

    local running = client.run({
      socket_path = path,
      exit = false,
      read_input = function()
        input_called = true
        return nil
      end,
    })
    assert.is_true(running)

    assert.is_true(
      vim.wait(3000, function()
        return vim.bo.filetype ~= "polkit"
      end),
      "client did not close"
    )
    assert.are.equal(false, input_called)
    assert.are.equal("error", done_events[1][1])
    assert.is_true(done_events[1][2]:find("invalid daemon message", 1, true) ~= nil)
  end)
end)
