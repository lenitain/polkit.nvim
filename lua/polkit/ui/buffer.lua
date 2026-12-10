local M = {}

---Run `callback` with autocommands disabled.
---
---The UI buffer is a scratch surface for one password. User `FileType`,
---`BufEnter` and statusline handlers would pay their setup cost on a process
---that is about to exit; keep them out of the critical path.
---@param callback fun(): any
---@return any
local function without_autocmds(callback)
  local eventignore = vim.o.eventignore
  vim.o.eventignore = "all"
  local ok, result = pcall(callback)
  vim.o.eventignore = eventignore
  if not ok then
    error(result, 0)
  end
  return result
end

---@class polkit.BufferHandle
---@field buf integer
---@field win integer
---@field previous_buf integer

---Create the scratch buffer and show it in the current window.
---@return polkit.BufferHandle
function M.create()
  return without_autocmds(function()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.bo[buf].buftype = "acwrite"
    vim.bo[buf].bufhidden = "wipe"
    vim.bo[buf].swapfile = false
    vim.bo[buf].undolevels = -1
    vim.bo[buf].modifiable = false
    vim.bo[buf].filetype = "polkit"
    -- `acwrite` gives the buffer a write command without a file; the name is
    -- required for `:w` to reach BufWriteCmd. A plain `nofile` buffer refuses
    -- the write before the autocommand runs.
    vim.api.nvim_buf_set_name(buf, "polkit://request/" .. buf)

    local win = vim.api.nvim_get_current_win()
    local previous_buf = vim.api.nvim_win_get_buf(win)
    vim.api.nvim_win_set_buf(win, buf)

    return { buf = buf, win = win, previous_buf = previous_buf }
  end)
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
