local config = require("polkit.config")
local protocol = require("polkit.protocol")
local ui = require("polkit.ui")

local M = {}

local uv = vim.uv or vim.loop

-- Keep the final state on screen for a moment before the scratch buffer is
-- closed. The daemon starts one UI process per request.
local CLOSE_DELAY_MS = 200

---@class polkit.RunOpts
---@field exit boolean? Quit nvim when the request ends (default true)
---@field socket_path string? Override POLKIT_AGENTD_SOCKET
---@field read_input polkit.ReadInput? Override the keyboard reader

---Connect to polkit-agentd and run one UI request.
---
---Returns false when the daemon socket is not configured. Connection and
---protocol failures are reported through `vim.notify` and end the UI.
---@param opts polkit.RunOpts?
---@return boolean
function M.run(opts)
  opts = opts or {}
  local exit_on_done = opts.exit ~= false
  if exit_on_done then
    -- The daemon starts one UI process per request. Disable ShaDa and command
    -- history so an Ex command typed on the response line cannot persist the
    -- secret outside this process.
    vim.o.shada = ""
    vim.o.history = 0
  end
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

  local display = config.get()
  local renderer = ui.render.new(display)
  local hooks = display.hooks or {}
  local read_input = opts.read_input or ui.input.read
  local finished = false
  local tx

  ---@param result string
  ---@param message string?
  local function hook_done(result, message)
    if not hooks.on_done then
      return
    end
    local ok, err = pcall(hooks.on_done, result, message)
    if not ok then
      vim.notify("polkit: on_done hook failed: " .. tostring(err), vim.log.levels.WARN)
    end
  end

  local function quit()
    if finished then
      return
    end
    finished = true
    ui.input.abort()
    if tx then
      tx:close()
    end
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

  local function fail(message)
    if finished then
      return
    end
    hook_done("error", message)
    vim.notify("polkit: " .. message, vim.log.levels.ERROR)
    quit()
  end

  local function send(message)
    if finished or not tx then
      return
    end

    local ok, err = pcall(function()
      tx:send(protocol.encode(message))
    end)
    if not ok then
      fail(tostring(err))
    end
  end

  local function cancel(id)
    if not id then
      return
    end
    send({ type = "cancel", id = id })
    if finished then
      return
    end
    renderer:set_done("cancelled")
    quit()
  end

  local session_state
  tx = ui.transport.new({
    on_line = function(line)
      if finished then
        return
      end

      local ok, message = pcall(protocol.decode, line)
      if not ok then
        fail("invalid daemon message: " .. tostring(message))
        return
      end

      local handled, err = pcall(session_state.handle, session_state, message)
      if not handled then
        fail(tostring(err))
      end
    end,
    on_error = fail,
    on_eof = function()
      if not finished then
        renderer:set_done("error", "the daemon closed the connection")
        hook_done("error", "the daemon closed the connection")
      end
      quit()
    end,
  })

  if not tx then
    renderer:close()
    vim.notify("polkit: cannot create a socket pipe", vim.log.levels.ERROR)
    if exit_on_done then
      vim.cmd("cq")
    end
    return false
  end

  session_state = ui.session.new({
    render = renderer,
    display = display,
    send = send,
    read_input = read_input,
    cancel = cancel,
    finish = quit,
  })

  ---Writing either surface submits the active prompt. `:wq` is rewritten to
  ---`:write` so the UI stays open for the PAM result and the next prompt.
  ---`:q` is rewritten to `:q!` so an edited response line closes without the
  ---unsaved-changes prompt; `QuitPre` turns it into cancellation.
  for _, buf in ipairs({ renderer.surface.info_buf, renderer.surface.input_buf }) do
    vim.api.nvim_create_autocmd("BufWriteCmd", {
      buffer = buf,
      callback = function()
        ui.input.submit()
      end,
    })
    vim.api.nvim_buf_call(buf, function()
      vim.cmd("cnoreabbrev <buffer> wq write")
      vim.cmd("cnoreabbrev <buffer> q q!")
    end)
  end

  ---Cancel through the active input reader when it is reading, otherwise
  ---cancel the request while the daemon runs PAM. `:q` keeps the same meaning
  ---for the whole request, including the wait between attempts.
  local function cancel_ui()
    if finished then
      return
    end
    if ui.input.cancel() then
      return
    end
    session_state:cancel()
  end

  for _, buf in ipairs({ renderer.surface.info_buf, renderer.surface.input_buf }) do
    vim.api.nvim_create_autocmd("QuitPre", {
      buffer = buf,
      callback = cancel_ui,
    })
    vim.api.nvim_create_autocmd("BufWipeout", {
      buffer = buf,
      callback = cancel_ui,
    })
  end

  for _, win in ipairs({ renderer.surface.info_win, renderer.surface.input_win }) do
    vim.api.nvim_create_autocmd("WinClosed", {
      pattern = tostring(win),
      callback = cancel_ui,
    })
  end

  tx:connect(socket_path, function(err)
    if err then
      fail("cannot connect to " .. socket_path .. ": " .. tostring(err))
      return
    end

    send({
      type = "hello",
      version = protocol.VERSION,
      pid = uv.os_getpid(),
      mode = "per_request",
    })
  end)
  tx:read_start()

  return true
end

return M
