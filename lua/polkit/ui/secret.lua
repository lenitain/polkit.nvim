local M = {}

---@param line string
---@return string[]
local function chars(line)
  if line == "" then
    return {}
  end
  return vim.fn.split(line, "\\zs")
end

---@param list string[]
---@return string
local function join(list)
  return table.concat(list)
end

---@param count integer
---@return string
local function stars(count)
  return string.rep("*", count)
end

---@class polkit.Secret
---@field private surface polkit.Surface
---@field private buf integer
---@field private text string[]
---@field private pending string[]
---@field private actual string
---@field private history table[]
---@field private index integer
---@field private last_change table?
---@field private suppress boolean
---@field private mask_scheduled boolean
---@field private group integer
---@field private closed boolean
local Secret = {}
Secret.__index = Secret

---Create the secret state for the active response buffer.
---
---Typed characters are replaced with `*` in `InsertCharPre`. `on_bytes` gives
---the exact changed range, so deletions are applied at the cursor rather than
---at the end of the run of identical mask characters.
---@param surface polkit.Surface
---@return polkit.Secret
function M.new(surface)
  local self = setmetatable({
    surface = surface,
    buf = surface.input_buf,
    text = {},
    pending = {},
    actual = "",
    history = {},
    index = 0,
    last_change = nil,
    suppress = false,
    mask_scheduled = false,
    group = vim.api.nvim_create_augroup("polkit_secret", { clear = true }),
    closed = false,
  }, Secret)

  self:record()
  self.actual = vim.api.nvim_buf_get_lines(self.buf, 0, 1, false)[1] or ""
  self:attach()
  return self
end

function Secret:attach()
  vim.api.nvim_create_autocmd("InsertCharPre", {
    group = self.group,
    buffer = self.buf,
    callback = function()
      local char = vim.v.char
      if char == "" then
        return
      end
      self.pending[#self.pending + 1] = char
      vim.v.char = "*"
    end,
  })

  vim.api.nvim_buf_attach(self.buf, false, {
    on_bytes = function(
      _,
      _,
      _,
      start_row,
      start_col,
      _,
      old_end_row,
      old_end_col,
      _,
      new_end_row,
      new_end_col
    )
      self:on_bytes(start_row, start_col, old_end_row, old_end_col, new_end_row, new_end_col)
    end,
  })
end

---Return the real response value.
---@return string
function Secret:value()
  return join(self.text)
end

---Save the current visible and real state as an undo step.
function Secret:record()
  local snapshot = { display = stars(#self.text), text = self:value() }
  local current = self.history[self.index]
  if current and current.display == snapshot.display and current.text == snapshot.text then
    return
  end

  for index = #self.history, self.index + 1, -1 do
    table.remove(self.history, index)
  end
  self.history[#self.history + 1] = snapshot
  if #self.history > 100 then
    table.remove(self.history, 1)
  end
  self.index = #self.history
end

---Extend the current undo step for a contiguous typed insertion.
function Secret:update_history()
  if self.index < #self.history then
    self:record()
    return
  end
  if self.index > 0 then
    self.history[self.index] = { display = stars(#self.text), text = self:value() }
  end
end

---@param line string
---@param cursor_index integer?
function Secret:set_display(line, cursor_index)
  self.suppress = true
  vim.bo[self.buf].modifiable = true
  vim.api.nvim_buf_set_lines(self.buf, 0, -1, false, { line })
  self.suppress = false
  self.actual = line
  if cursor_index then
    self:set_cursor(cursor_index)
  end
end

function Secret:mask()
  self.mask_scheduled = false
  if self.closed or self.suppress then
    return
  end

  local line = stars(#self.text)
  local actual = vim.api.nvim_buf_get_lines(self.buf, 0, 1, false)[1] or ""
  if actual == line then
    return
  end

  local cursor_index
  if
    vim.api.nvim_win_is_valid(self.surface.input_win)
    and vim.api.nvim_get_current_win() == self.surface.input_win
  then
    local cursor = vim.api.nvim_win_get_cursor(self.surface.input_win)
    cursor_index = vim.fn.strchars(actual:sub(1, cursor[2]))
  end
  self:set_display(line, cursor_index)
end

function Secret:schedule_mask()
  if self.closed or self.mask_scheduled then
    return
  end
  self.mask_scheduled = true
  vim.schedule(function()
    self:mask()
  end)
end

---Apply one granular buffer change to the secret value.
---@param start_row integer
---@param start_col integer
---@param old_end_row integer
---@param old_end_col integer
---@param new_end_row integer
---@param new_end_col integer
function Secret:on_bytes(start_row, start_col, old_end_row, old_end_col, new_end_row, new_end_col)
  if self.closed or self.suppress then
    return
  end

  local lines = vim.api.nvim_buf_get_lines(self.buf, 0, -1, false)
  if #lines ~= 1 then
    self.pending = {}
    self.actual = lines[1] or ""
    self:schedule_mask()
    return
  end

  local line = lines[1] or ""

  -- A linewise change on a one-line response replaces the visible line. `dd`
  -- leaves an empty line; `cc` and whole-line replacements keep one line.
  -- Changes that create extra lines are reverted by the one-line guard.
  if start_row ~= 0 or old_end_row ~= 0 or new_end_row ~= 0 then
    local new_chars = chars(line)
    local new_secret = {}
    local needs_mask = false
    for _, char in ipairs(new_chars) do
      if char == "*" and self.pending[1] ~= nil then
        new_secret[#new_secret + 1] = table.remove(self.pending, 1)
      else
        new_secret[#new_secret + 1] = char
        if char ~= "*" then
          needs_mask = true
        end
      end
    end

    self.last_change = { start = 0, old_len = #self.text, new = new_secret }
    self.text = new_secret
    self.pending = {}
    self.actual = line
    self:record()
    if needs_mask then
      self:schedule_mask()
    end
    return
  end

  local start_char = vim.fn.strchars(line:sub(1, start_col))
  local old_bytes = self.actual:sub(start_col + 1, start_col + old_end_col)
  local old_count = vim.fn.strchars(old_bytes)
  local new_text = line:sub(start_col + 1, start_col + new_end_col)
  local new_chars = chars(new_text)
  local inserted = {}
  local typed = 0
  local needs_mask = false

  for _, char in ipairs(new_chars) do
    if char == "*" and self.pending[1] ~= nil then
      inserted[#inserted + 1] = table.remove(self.pending, 1)
      typed = typed + 1
    else
      inserted[#inserted + 1] = char
      if char ~= "*" then
        needs_mask = true
      end
    end
  end

  if #new_chars == 0 then
    self.pending = {}
  end

  for _ = 1, old_count do
    if self.text[start_char + 1] ~= nil then
      table.remove(self.text, start_char + 1)
    end
  end
  for offset, char in ipairs(inserted) do
    table.insert(self.text, start_char + offset, char)
  end
  self.actual = line

  local grouped = old_count == 0
    and typed == #inserted
    and #inserted > 0
    and self.last_change ~= nil
    and self.last_change.old_len == 0
    and self.last_change.start + #self.last_change.new == start_char

  if grouped then
    for _, char in ipairs(inserted) do
      self.last_change.new[#self.last_change.new + 1] = char
    end
    self:update_history()
  else
    self.last_change = { start = start_char, old_len = old_count, new = inserted }
    self:record()
  end

  if needs_mask then
    self:schedule_mask()
  end
end

---@param snapshot table
function Secret:restore(snapshot)
  self.pending = {}
  self.text = chars(snapshot.text)
  self:set_display(snapshot.display, #chars(snapshot.display))
end

function Secret:undo()
  if self.closed or self.index <= 1 then
    return
  end
  self.index = self.index - 1
  self:restore(self.history[self.index])
end

function Secret:redo()
  if self.closed or self.index >= #self.history then
    return
  end
  self.index = self.index + 1
  self:restore(self.history[self.index])
end

---Return the cursor as an insertion index into the visible line.
---@return integer
function Secret:cursor_index()
  if not vim.api.nvim_win_is_valid(self.surface.input_win) then
    return #self.text
  end
  if vim.api.nvim_get_current_win() ~= self.surface.input_win then
    return #self.text
  end

  local line = vim.api.nvim_buf_get_lines(self.buf, 0, 1, false)[1] or ""
  local cursor = vim.api.nvim_win_get_cursor(self.surface.input_win)
  return vim.fn.strchars(line:sub(1, cursor[2]))
end

---@param index integer
function Secret:set_cursor(index)
  if not vim.api.nvim_win_is_valid(self.surface.input_win) then
    return
  end
  local line = vim.api.nvim_buf_get_lines(self.buf, 0, 1, false)[1] or ""
  local list = chars(line)
  local byte = 0
  if index > 0 then
    byte = #table.concat(list, "", 1, math.min(index, #list))
  end
  if index >= #list then
    byte = #line
  end
  pcall(vim.api.nvim_win_set_cursor, self.surface.input_win, { 1, byte })
end

---Repeat the last logical insert, delete or replace at the cursor.
function Secret:repeat_last()
  local change = self.last_change
  if self.closed or not change then
    return
  end

  local start = self:cursor_index()
  for _ = 1, change.old_len do
    if self.text[start + 1] ~= nil then
      table.remove(self.text, start + 1)
    end
  end
  for offset, char in ipairs(change.new) do
    table.insert(self.text, start + offset, char)
  end

  self.last_change = { start = start, old_len = change.old_len, new = change.new }
  self:set_display(stars(#self.text), start + #change.new)
  self:record()
end

function Secret:detach()
  if self.closed then
    return
  end
  self.closed = true
  if self.buf and vim.api.nvim_buf_is_valid(self.buf) then
    pcall(vim.api.nvim_buf_detach, self.buf)
  end
  pcall(vim.api.nvim_del_augroup_by_id, self.group)
end

M.Secret = Secret

return M
