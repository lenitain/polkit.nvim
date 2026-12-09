local uv = vim.uv or vim.loop

local M = {}

---@param mode integer
---@return integer
local function permissions(mode)
  return bit.band(mode, 511)
end

function M.check()
  vim.health.start("polkit.nvim")

  if vim.fn.has("nvim-0.10") == 1 then
    vim.health.ok("Neovim >= 0.10")
  else
    vim.health.error("polkit.nvim requires Neovim >= 0.10")
  end

  if vim.json and vim.base64 and vim.uv then
    vim.health.ok("vim.json, vim.base64 and vim.uv are available")
  else
    vim.health.error("polkit.nvim needs vim.json, vim.base64 and vim.uv")
  end

  local socket_path = vim.env.POLKIT_AGENTD_SOCKET
  if not socket_path or socket_path == "" then
    vim.health.info("POLKIT_AGENTD_SOCKET is not set (expected outside a daemon-spawned UI)")
  else
    local stat = uv.fs_stat(socket_path)
    if not stat then
      vim.health.error("POLKIT_AGENTD_SOCKET points to a missing path: " .. socket_path)
    elseif stat.type ~= "socket" then
      vim.health.error("POLKIT_AGENTD_SOCKET is not a socket: " .. socket_path)
    else
      vim.health.ok("UI socket exists: " .. socket_path)
      local mode = permissions(stat.mode)
      if mode == 384 then
        vim.health.ok("UI socket mode is 0600")
      else
        vim.health.warn(string.format("UI socket mode is %04o, expected 0600", mode))
      end
    end
  end

  local loaded = pcall(require, "polkit")
  if loaded then
    vim.health.ok("polkit.nvim is loadable")
  else
    vim.health.error("polkit.nvim is not loadable; install it as a Neovim plugin")
  end

  local has_lazy = pcall(require, "lazy")
  if has_lazy then
    vim.health.ok("lazy.nvim is available for the documented ui.command")
  else
    vim.health.info("lazy.nvim is not available; use require('polkit').run() in ui.command")
  end
end

return M
