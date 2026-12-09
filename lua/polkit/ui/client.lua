local input = require("polkit.ui.input")
local protocol = require("polkit.protocol")
local render = require("polkit.ui.render")
local session = require("polkit.ui.session")

local M = {}

local uv = vim.uv or vim.loop

-- Keep the final state on screen for a moment before the scratch buffer is
-- closed. The daemon starts one UI process per request.
local CLOSE_DELAY_MS = 200

---@class polkit.RunOpts
---@field exit boolean? Quit nvim when the request ends (default true)
---@field socket_path string? Override POLKIT_AGENTD_SOCKET
---@field read_input (fun(prompt: string, secret: boolean, on_done: fun(value: string?), on_change: fun(text: string)?))? Override the keyboard reader

---Connect to polkit-agentd and run one UI request.
---
---Returns false when the daemon socket is not configured. Connection and
---protocol failures are reported through `vim.notify` and end the UI.
---@param opts polkit.RunOpts?
---@return boolean
function M.run(opts)
  opts = opts or {}
  local exit_on_done = opts.exit ~= false
  local socket_path = opts.socket_path or vim.env.POLKIT_AGENTD_SOCKET
  if not socket_path or socket_path == "" then
    vim.notify(
      "polkit: POLKIT_AGENTD_SOCKET is not set; polkit.nvim must be started by polkit-agentd",
      vim.log.levels.ERROR
    )
    if exit_on_done then
      vim.cmd("cq")
    end
    return false
  end

  local renderer = render.new()
  local pipe = uv.new_pipe(false)
  if not pipe then
    renderer:close()
    vim.notify("polkit: cannot create a socket pipe", vim.log.levels.ERROR)
    if exit_on_done then
      vim.cmd("cq")
    end
    return false
  end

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
    end, CLOSE_DELAY_MS)
  end

  local function send(message)
    if closed then
      return
    end
    local ok, err = pcall(function()
      pipe:write(protocol.encode(message) .. "\n", function(write_err)
        if write_err then
          vim.schedule(function()
            if not closed then
              vim.notify(
                "polkit: cannot send to daemon: " .. tostring(write_err),
                vim.log.levels.ERROR
              )
            end
            quit()
          end)
        end
      end)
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

  local session_state = session.new({
    render = renderer,
    send = send,
    read_input = opts.read_input or input.read,
    cancel = cancel,
    finish = quit,
  })

  local function drain()
    if finished then
      return
    end

    while not finished do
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
        local handled, err = pcall(session_state.handle, session_state, message)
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
        if closed then
          return
        end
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
      if finished then
        return
      end
      buffer = buffer .. data
      drain()
    end)
  end)

  return true
end

return M
