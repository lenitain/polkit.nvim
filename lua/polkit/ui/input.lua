local M = {}

---@class polkit.LineEditor
---@field private chars string[]
---@field private secret boolean
local LineEditor = {}
LineEditor.__index = LineEditor

---Create a line editor.
---
---A line editor keeps one table entry per visible character. Feeding a pasted
---run of characters adds each character separately, so backspace and the
---secret mask behave the same as for typed input.
---@param secret boolean
---@return polkit.LineEditor
function M.new(secret)
  return setmetatable({ chars = {}, secret = secret }, LineEditor)
end

---@param char string
local function append(self, char)
  for _, part in ipairs(vim.fn.split(char, "\\zs")) do
    table.insert(self.chars, part)
  end
end

---Apply one keypress to the displayed line.
---
---Returns true when the value or display changed. Enter, Escape and the other
---keys that Vim handles itself are ignored here; the response is submitted by
---writing the buffer, not by a key.
---@param char string
---@return boolean changed
function LineEditor:feed(char)
  if char == "\127" or char == "\8" then
    table.remove(self.chars)
    return true
  end

  if char == "\21" then
    self.chars = {}
    return true
  end

  if char == "\23" then
    while #self.chars > 0 and self.chars[#self.chars]:match("%s") do
      table.remove(self.chars)
    end
    while #self.chars > 0 and not self.chars[#self.chars]:match("%s") do
      table.remove(self.chars)
    end
    return true
  end

  -- Other escape sequences are arrows, function keys or terminal responses.
  if char:sub(1, 1) == "\27" then
    return false
  end

  -- Special keys are encoded with a leading K_SPECIAL byte. Backspace is
  -- normalized before it reaches the editor; other special keys are ignored.
  if char:sub(1, 1) == "\128" then
    return false
  end

  if char:byte() and char:byte() >= 32 then
    append(self, char)
    return true
  end

  return false
end

---@return string
function LineEditor:value()
  return table.concat(self.chars)
end

---@return string
function LineEditor:display()
  if self.secret then
    return string.rep("*", #self.chars)
  end
  return self:value()
end

local INPUT_GROUP = "polkit_input"

---The submit and finish functions and buffer of the prompt that is currently
---reading input, if any.
---@type fun()?
local active_submit = nil
---@type fun(value: string?)?
local active_finish = nil
---@type integer?
local active_buf = nil

---Submit the prompt that is currently reading input.
---
---Returns false when no prompt is active in the current buffer.
---@return boolean
function M.submit()
  if not active_submit or active_buf ~= vim.api.nvim_get_current_buf() then
    return false
  end

  local submit = active_submit
  active_submit = nil
  submit()
  return true
end

---Cancel the prompt that is currently reading input.
---
---Returns false when no prompt is active in the current buffer, so the caller
---can fall back to cancelling the request while it waits for the daemon.
---@return boolean
function M.cancel()
  if not active_finish or active_buf ~= vim.api.nvim_get_current_buf() then
    return false
  end

  local finish = active_finish
  active_submit = nil
  active_finish = nil
  active_buf = nil
  finish(nil)
  return true
end

---Start reading one line with insert and normal modes.
---
---`prompt` is a label shown on its own line; the response is rendered below it.
---`on_change` receives the prompt and the current display. `on_done` receives
---the submitted value, or nil when the user cancels. This function returns
---before the user has typed anything.
---
---The prompt starts in insert mode. Writing the buffer submits through
---`M.submit`; the caller handles cancellation. Typed characters are recorded
---through `InsertCharPre` and kept in this module; the buffer only receives the
---prompt label and the masked display.
---@param prompt string
---@param secret boolean
---@param on_done fun(value: string?)
---@param on_change fun(prompt: string, text: string)?
function M.read(prompt, secret, on_done, on_change)
  local editor = M.new(secret)
  local buf = vim.api.nvim_get_current_buf()
  local finished = false
  local draw_scheduled = false

  local function draw()
    draw_scheduled = false
    if finished or not on_change then
      return
    end
    on_change(prompt, editor:display())
  end

  local function schedule_draw()
    if finished or draw_scheduled or not on_change then
      return
    end
    draw_scheduled = true
    vim.schedule(draw)
  end

  local function edit(key)
    if editor:feed(key) then
      draw()
    end
  end

  local group = vim.api.nvim_create_augroup(INPUT_GROUP, { clear = true })
  local mappings = {}

  ---@param mode string
  ---@param lhs string
  ---@param rhs fun()
  local function map(mode, lhs, rhs)
    vim.keymap.set(mode, lhs, rhs, { buffer = buf, nowait = true })
    mappings[#mappings + 1] = { mode, lhs }
  end

  local function focus_input()
    if on_change then
      on_change(prompt, editor:display())
    end
  end

  ---Neovim refuses to enter Insert mode in a non-modifiable buffer. Open the
  ---buffer for the mode switch only; `InsertEnter` restores the read-only state
  ---before a character can be inserted.
  local function start_insert()
    vim.bo[buf].modifiable = true
    vim.cmd("startinsert")
  end

  ---@param value string?
  local function finish(value)
    if finished then
      return
    end
    finished = true
    if active_finish == finish then
      active_submit = nil
      active_finish = nil
      active_buf = nil
    end

    pcall(vim.api.nvim_del_augroup_by_name, INPUT_GROUP)
    for _, mapping in ipairs(mappings) do
      pcall(vim.keymap.del, mapping[1], mapping[2], { buffer = buf })
    end

    vim.cmd("stopinsert")
    on_done(value)
  end

  local function submit()
    finish(editor:value())
  end

  active_submit = submit
  active_finish = finish
  active_buf = buf

  vim.api.nvim_create_autocmd("InsertCharPre", {
    group = group,
    buffer = buf,
    callback = function()
      local char = vim.v.char
      vim.v.char = ""
      if editor:feed(char) then
        schedule_draw()
      end
    end,
  })

  vim.api.nvim_create_autocmd("InsertEnter", {
    group = group,
    buffer = buf,
    callback = function()
      vim.bo[buf].modifiable = false
    end,
  })

  for _, lhs in ipairs({ "i", "a", "I", "A" }) do
    map("n", lhs, function()
      focus_input()
      start_insert()
    end)
  end

  map("i", "<CR>", function() end)
  map("i", "<NL>", function() end)
  map("i", "<BS>", function()
    edit("\127")
  end)
  map("i", "<C-U>", function()
    edit("\21")
  end)
  map("i", "<C-W>", function()
    edit("\23")
  end)
  map("i", "<Tab>", function() end)
  map("i", "<Del>", function() end)

  draw()
  start_insert()
end

M.LineEditor = LineEditor

return M
