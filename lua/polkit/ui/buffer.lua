local M = {}

---Run `callback` with autocommands disabled.
---
---The UI buffers are scratch surfaces for one password. User `FileType`,
---`BufEnter` and statusline handlers would pay their setup cost on a process
---that is about to exit; keep them out of the critical path.
---@param callback fun(): any
---@return any
function M.without_autocmds(callback)
  local eventignore = vim.o.eventignore
  vim.o.eventignore = "all"
  local ok, result = pcall(callback)
  vim.o.eventignore = eventignore
  if not ok then
    error(result, 0)
  end
  return result
end

---Create an `acwrite` scratch buffer with a `polkit://` name.
---
---`acwrite` gives the buffer a write command without a file; the name is
---required for `:w` to reach `BufWriteCmd`. A plain `nofile` buffer refuses
---the write before the autocommand runs.
---@param prefix string
---@return integer
function M.create(prefix)
  return M.without_autocmds(function()
    local buf = vim.api.nvim_create_buf(false, true)
    vim.bo[buf].buftype = "acwrite"
    vim.bo[buf].bufhidden = "wipe"
    vim.bo[buf].swapfile = false
    vim.bo[buf].undofile = false
    vim.bo[buf].undolevels = -1
    vim.bo[buf].modifiable = false
    vim.bo[buf].filetype = "polkit"
    vim.bo[buf].textwidth = 0
    vim.bo[buf].wrapmargin = 0
    vim.bo[buf].formatoptions = ""
    vim.bo[buf].autoindent = false
    vim.bo[buf].smartindent = false
    vim.bo[buf].cindent = false
    vim.bo[buf].expandtab = false
    vim.bo[buf].softtabstop = 0
    vim.bo[buf].modeline = false
    vim.api.nvim_buf_set_name(buf, prefix .. buf)
    return buf
  end)
end

return M
