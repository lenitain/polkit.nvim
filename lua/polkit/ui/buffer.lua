local M = {}

---@class polkit.BufferHandle
---@field buf integer
---@field win integer
---@field previous_buf integer

---Create the scratch buffer and show it in the current window.
---@return polkit.BufferHandle
function M.create()
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].swapfile = false
  vim.bo[buf].undolevels = -1
  vim.bo[buf].modifiable = false
  vim.bo[buf].filetype = "polkit"

  local win = vim.api.nvim_get_current_win()
  local previous_buf = vim.api.nvim_win_get_buf(win)
  vim.api.nvim_win_set_buf(win, buf)

  return { buf = buf, win = win, previous_buf = previous_buf }
end

---Restore the previous buffer and delete the scratch buffer.
---@param handle polkit.BufferHandle
function M.close(handle)
  if not handle.buf or not vim.api.nvim_buf_is_valid(handle.buf) then
    return
  end

  if
    vim.api.nvim_win_is_valid(handle.win) and vim.api.nvim_win_get_buf(handle.win) == handle.buf
  then
    if handle.previous_buf and vim.api.nvim_buf_is_valid(handle.previous_buf) then
      pcall(vim.api.nvim_win_set_buf, handle.win, handle.previous_buf)
    end
  end

  pcall(vim.api.nvim_buf_delete, handle.buf, { force = true })
end

return M
