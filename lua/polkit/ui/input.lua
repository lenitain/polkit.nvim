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

---Apply one keypress.
---
---Actions are `submit`, `cancel`, `edit` (the displayed line changed) and
---`ignore`. Enter on an empty line is a valid empty response.
---@param char string
---@return "submit"|"cancel"|"edit"|"ignore"
function LineEditor:feed(char)
  if char == "\r" or char == "\n" then
    return "submit"
  end

  if char == "\27" or char == "\3" or char == "\4" then
    return "cancel"
  end

  if char == "\127" or char == "\8" then
    table.remove(self.chars)
    return "edit"
  end

  if char == "\21" then
    self.chars = {}
    return "edit"
  end

  if char == "\23" then
    while #self.chars > 0 and self.chars[#self.chars]:match("%s") do
      table.remove(self.chars)
    end
    while #self.chars > 0 and not self.chars[#self.chars]:match("%s") do
      table.remove(self.chars)
    end
    return "edit"
  end

  -- Other escape sequences are arrows, function keys or terminal responses.
  if char:sub(1, 1) == "\27" then
    return "ignore"
  end

  if char:byte() and char:byte() >= 32 then
    append(self, char)
    return "edit"
  end

  return "ignore"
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

local function clear_prompt()
  vim.api.nvim_echo({ { "" } }, false, {})
end

---Read one line with the terminal key loop used by the request buffer.
---
---Returns nil when the user cancels. An empty string is a submitted empty
---response and must stay distinct from cancellation.
---@param prompt string
---@param secret boolean
---@return string?
function M.read(prompt, secret)
  local editor = M.new(secret)

  local function draw()
    vim.api.nvim_echo({ { prompt .. editor:display(), "Question" } }, false, {})
    vim.cmd("redraw")
  end

  draw()
  while true do
    local ok, char = pcall(vim.fn.getcharstr)
    if not ok then
      clear_prompt()
      return nil
    end

    local action = editor:feed(char)
    if action == "submit" then
      clear_prompt()
      return editor:value()
    end
    if action == "cancel" then
      clear_prompt()
      return nil
    end
    if action == "edit" then
      draw()
    end
  end
end

M.LineEditor = LineEditor

return M
