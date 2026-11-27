local protocol = require("polkit.protocol")
local render = require("polkit.ui.render")

local M = {}

local uv = vim.uv or vim.loop

local function read_input(prompt, secret)
  local chars = {}

  local function draw()
    local shown = secret and string.rep("*", #chars) or table.concat(chars)
    vim.api.nvim_echo({ { prompt .. shown, "Question" } }, false, {})
    vim.cmd("redraw")
  end

  draw()
  while true do
    local ok, char = pcall(vim.fn.getcharstr)
    if not ok then
      vim.api.nvim_echo({ { "" } }, false, {})
      return nil
    end

    if char == "\r" or char == "\n" then
      vim.api.nvim_echo({ { "" } }, false, {})
      return table.concat(chars)
    elseif char == "\27" or char == "\3" or char == "\4" then
      vim.api.nvim_echo({ { "" } }, false, {})
      return nil
    elseif char == "\127" or char == "\128" or char == "\8" then
      table.remove(chars)
      draw()
    elseif char == "\21" then
      chars = {}
      draw()
    elseif char == "\23" then
      while #chars > 0 and chars[#chars]:match("%s") do
        table.remove(chars)
      end
      while #chars > 0 and not chars[#chars]:match("%s") do
        table.remove(chars)
      end
      draw()
    elseif #char > 1 and char:sub(1, 1) == "\27" then
      -- Ignore other escape sequences (arrows, function keys).
    elseif char:byte() and char:byte() >= 32 then
      table.insert(chars, char)
      draw()
    end
  end
end

function M.run(opts)
  opts = opts or {}
  local exit_on_done = opts.exit ~= false
  local socket_path = vim.env.POLKIT_AGENTD_SOCKET
  if not socket_path or socket_path == "" then
    error("POLKIT_AGENTD_SOCKET is not set; polkit.nvim must be started by polkit-agentd")
  end

  local renderer = render.new()
  local pipe = uv.new_pipe(false)
  local buffer = ""
  local closed = false
  local finished = false

  local function close()
    if closed then
      return
    end
    closed = true
    pcall(function()
      pipe:read_stop()
    end)
    pcall(function()
      pipe:close()
    end)
  end

  local function quit()
    if finished then
      return
    end
    finished = true
    close()
    vim.defer_fn(function()
      if exit_on_done then
        vim.cmd("qa!")
      else
        renderer:close()
        if renderer.done then
          vim.notify(renderer.done, vim.log.levels.INFO)
        end
      end
    end, 200)
  end

  local function send(message)
    if closed then
      return
    end
    local ok, err = pcall(function()
      pipe:write(protocol.encode(message) .. "\n")
    end)
    if not ok then
      vim.notify("polkit: cannot send to daemon: " .. tostring(err), vim.log.levels.ERROR)
      quit()
    end
  end

  local function cancel(id)
    send({ type = "cancel", id = id })
    renderer:set_done("cancelled")
    quit()
  end

  local function handle(message)
    if message.type == "auth_request" then
      renderer:set_request(message)
      local identities = message.identities or {}
      if #identities == 1 then
        renderer:set_identity(identities[1])
        send({
          type = "select_identity",
          id = message.id,
          uid = identities[1].uid,
        })
        return
      end

      local choice = read_input("Authenticate as [1]: ", false)
      if choice == nil then
        cancel(message.id)
        return
      end
      local index = tonumber(choice) or 1
      if index < 1 or index > #identities then
        index = 1
      end
      renderer:set_identity(identities[index])
      send({
        type = "select_identity",
        id = message.id,
        uid = identities[index].uid,
      })
    elseif message.type == "prompt" then
      renderer:set_prompt(message.text)
      local value = read_input(message.text, not message.echo)
      if value == nil then
        cancel(message.id)
        return
      end
      send({
        type = "respond",
        id = message.id,
        value = protocol.encode_secret(value),
      })
      renderer:set_info("Waiting for authentication…")
    elseif message.type == "info" then
      renderer:set_info(message.text)
    elseif message.type == "error" then
      renderer:set_error(message.text, message.attempt, message.max_attempts)
    elseif message.type == "cancel_request" then
      renderer:set_done("cancelled", message.reason)
      quit()
    elseif message.type == "done" then
      renderer:set_done(message.result, message.message)
      quit()
    end
  end

  local function drain()
    while true do
      local newline = buffer:find("\n", 1, true)
      if not newline then
        break
      end
      local line = buffer:sub(1, newline - 1)
      buffer = buffer:sub(newline + 1)
      if line ~= "" then
        local ok, message = pcall(protocol.decode, line)
        if not ok then
          vim.notify("polkit: invalid daemon message: " .. tostring(message), vim.log.levels.ERROR)
          quit()
          return
        end
        local handled, err = pcall(handle, message)
        if not handled then
          vim.notify("polkit: " .. tostring(err), vim.log.levels.ERROR)
          quit()
          return
        end
      end
    end
  end

  pipe:connect(socket_path, function(err)
    if err then
      vim.schedule(function()
        vim.notify(
          "polkit: cannot connect to " .. socket_path .. ": " .. tostring(err),
          vim.log.levels.ERROR
        )
        quit()
      end)
      return
    end
    vim.schedule(function()
      send({
        type = "hello",
        version = protocol.VERSION,
        pid = uv.os_getpid(),
        mode = "per_request",
      })
    end)
  end)

  pipe:read_start(function(err, data)
    if err then
      vim.schedule(function()
        if not closed then
          vim.notify("polkit: socket error: " .. tostring(err), vim.log.levels.ERROR)
        end
        quit()
      end)
      return
    end
    if not data then
      vim.schedule(function()
        if not finished then
          renderer:set_done("error", "the daemon closed the connection")
        end
        quit()
      end)
      return
    end
    vim.schedule(function()
      buffer = buffer .. data
      drain()
    end)
  end)
end

return M
