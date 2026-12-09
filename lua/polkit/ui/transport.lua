local M = {}

local uv = vim.uv or vim.loop

---@class polkit.TransportCallbacks
---@field on_line fun(line: string)
---@field on_error fun(message: string)
---@field on_eof fun()

---@class polkit.Transport
---@field private pipe uv_pipe_t
---@field private buffer string
---@field private closed boolean
---@field private callbacks polkit.TransportCallbacks
local Transport = {}
Transport.__index = Transport

---@param callbacks polkit.TransportCallbacks
---@return polkit.Transport?
function M.new(callbacks)
  local pipe = uv.new_pipe(false)
  if not pipe then
    return nil
  end

  return setmetatable({
    pipe = pipe,
    buffer = "",
    closed = false,
    callbacks = callbacks,
  }, Transport)
end

---@param path string
---@param on_connect fun(err: string?)
function Transport:connect(path, on_connect)
  self.pipe:connect(path, function(err)
    vim.schedule(function()
      if self.closed then
        return
      end
      on_connect(err)
    end)
  end)
end

function Transport:read_start()
  self.pipe:read_start(function(err, data)
    vim.schedule(function()
      if self.closed then
        return
      end

      if err then
        self.callbacks.on_error("socket error: " .. tostring(err))
        return
      end

      if not data then
        self.callbacks.on_eof()
        return
      end

      self.buffer = self.buffer .. data
      while not self.closed do
        local newline = self.buffer:find("\n", 1, true)
        if not newline then
          break
        end

        local line = self.buffer:sub(1, newline - 1)
        self.buffer = self.buffer:sub(newline + 1)
        if line ~= "" then
          self.callbacks.on_line(line)
        end
      end
    end)
  end)
end

---Send one protocol line. The newline is added by the transport.
---@param line string
function Transport:send(line)
  if self.closed then
    return
  end

  local ok, err = pcall(function()
    self.pipe:write(line .. "\n", function(write_err)
      if write_err then
        vim.schedule(function()
          if not self.closed then
            self.callbacks.on_error("cannot send to daemon: " .. tostring(write_err))
          end
        end)
      end
    end)
  end)

  if not ok then
    self.callbacks.on_error("cannot send to daemon: " .. tostring(err))
  end
end

function Transport:close()
  if self.closed then
    return
  end
  self.closed = true

  pcall(function()
    self.pipe:read_stop()
  end)
  pcall(function()
    self.pipe:close()
  end)
end

return M
