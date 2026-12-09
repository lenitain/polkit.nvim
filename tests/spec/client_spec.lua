local assert = require("tests.assert")
local client = require("polkit.ui.client")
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
      read_input = function(prompt, secret, on_done, on_change)
        table.insert(prompts, { prompt = prompt, secret = secret })
        if on_change then
          on_change(prompt)
        end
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
end)
