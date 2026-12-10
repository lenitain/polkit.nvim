local buffer = require("polkit.ui.buffer")
local highlights = require("polkit.ui.highlights")

local M = {}

---Split a line into characters.
---@param line string
---@return string[]
local function chars(line)
  if line == "" then
    return {}
  end
  return vim.fn.split(line, "\\zs")
end

---Return the byte offset of a character index in `line`.
---@param list string[]
---@param index integer
---@return integer
local function byte_offset(list, index)
  if index <= 0 then
    return 0
  end
  return #table.concat(list, "", 1, math.min(index, #list))
end

---Return the first non-blank character index.
---@param list string[]
---@return integer
local function first_nonblank(list)
  for index, char in ipairs(list) do
    if not char:match("%s") then
      return index - 1
    end
  end
  return #list
end

---@class polkit.Surface
---@field info_buf integer
---@field info_win integer
---@field input_buf integer
---@field input_win integer
---@field previous_buf integer
---@field previous_win integer
---@field previous_view table
---@field previous_laststatus integer
---@field active boolean
---@field secret boolean
---@field closed boolean
---@field private guarding boolean
---@field private statusline_group integer
---@field private focus_mappings string[]
local Surface = {}
Surface.__index = Surface

---Create the read-only information surface and the editable response surface.
---
---The information buffer and the response buffer are separate because
---`modifiable` is a buffer option. The information buffer stays read-only while
---the response buffer uses Vim's native editing model.
---@return polkit.Surface
function M.new()
  highlights.define()

  local previous_win = vim.api.nvim_get_current_win()
  local previous_buf = vim.api.nvim_get_current_buf()
  local previous_view = vim.fn.winsaveview()
  local previous_laststatus = vim.o.laststatus

  local info_buf
  local input_buf
  local info_win
  local input_win

  buffer.without_autocmds(function()
    info_buf = buffer.create("polkit://request/")
    input_buf = buffer.create("polkit://response/")

    info_win = previous_win
    vim.api.nvim_win_set_buf(info_win, info_buf)

    vim.cmd("botright 1split")
    input_win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(input_win, input_buf)

    vim.wo[input_win].winfixheight = true
    vim.wo[input_win].number = false
    vim.wo[input_win].relativenumber = false
    vim.wo[input_win].signcolumn = "no"
    vim.wo[input_win].foldcolumn = "0"
    vim.wo[input_win].wrap = false
    vim.wo[input_win].spell = false
    vim.wo[input_win].list = false
    vim.wo[input_win].foldenable = false
    vim.wo[input_win].colorcolumn = ""
    vim.wo[input_win].scrolloff = 0
    vim.wo[input_win].sidescrolloff = 0
    vim.wo[input_win].cursorline = false
    vim.wo[input_win].winhighlight = "Normal:PolkitPrompt"
    vim.wo[input_win].statusline = " "
    vim.wo[input_win].winbar = ""
    vim.o.laststatus = 0

    vim.api.nvim_set_current_win(info_win)
  end)

  local surface = setmetatable({
    info_buf = info_buf,
    info_win = info_win,
    input_buf = input_buf,
    input_win = input_win,
    previous_buf = previous_buf,
    previous_win = previous_win,
    previous_view = previous_view,
    previous_laststatus = previous_laststatus,
    active = false,
    secret = false,
    closed = false,
    guarding = false,
    focus_mappings = {},
  }, Surface)

  -- Statusline plugins such as lualine can load after this surface and set
  -- `laststatus` from the value they see. Keep the two surfaces adjacent while
  -- the prompt owns the screen.
  surface.statusline_group =
    vim.api.nvim_create_augroup("polkit_surface_statusline", { clear = true })
  vim.api.nvim_create_autocmd("OptionSet", {
    group = surface.statusline_group,
    pattern = "laststatus",
    callback = function()
      if surface.closed or surface.guarding then
        return
      end
      if vim.o.laststatus ~= 0 then
        surface.guarding = true
        vim.o.laststatus = 0
        surface.guarding = false
      end
    end,
  })

  return surface
end

---@param kind "i"|"a"|"I"|"A"
function Surface:focus_input(kind)
  if not self.active or self.closed then
    return
  end
  if not vim.api.nvim_win_is_valid(self.input_win) then
    return
  end

  local line = self:input_text()
  local list = chars(line)
  local cursor = vim.api.nvim_win_get_cursor(self.input_win)
  local current = vim.fn.strchars(line:sub(1, cursor[2]))
  local target

  if kind == "i" then
    target = current
  elseif kind == "a" then
    target = math.min(current + 1, #list)
  elseif kind == "I" then
    target = first_nonblank(list)
  else
    target = #list
  end

  target = math.max(0, math.min(target, #list))
  vim.api.nvim_set_current_win(self.input_win)

  if target >= #list then
    vim.cmd("startinsert!")
    return
  end

  vim.api.nvim_win_set_cursor(self.input_win, { 1, byte_offset(list, target) })
  vim.cmd("startinsert")
end

function Surface:map_focus()
  if not vim.api.nvim_buf_is_valid(self.info_buf) then
    return
  end

  for _, lhs in ipairs({ "i", "a", "I", "A" }) do
    local ok = pcall(vim.keymap.set, "n", lhs, function()
      self:focus_input(lhs)
    end, { buffer = self.info_buf, nowait = true, silent = true })
    if ok then
      self.focus_mappings[#self.focus_mappings + 1] = lhs
    end
  end
end

function Surface:unmap_focus()
  if vim.api.nvim_buf_is_valid(self.info_buf) then
    for _, lhs in ipairs(self.focus_mappings) do
      pcall(vim.keymap.del, "n", lhs, { buffer = self.info_buf })
    end
  end
  self.focus_mappings = {}
end

---@param secret boolean
function Surface:activate_input(secret)
  self.active = true
  self.secret = secret

  if not vim.api.nvim_buf_is_valid(self.input_buf) then
    return
  end

  vim.bo[self.input_buf].modifiable = true
  vim.bo[self.input_buf].undolevels = secret and -1 or -123456
  vim.api.nvim_buf_set_lines(self.input_buf, 0, -1, false, { "" })
  vim.bo[self.input_buf].modified = false

  self:map_focus()

  if vim.api.nvim_win_is_valid(self.input_win) then
    vim.api.nvim_set_current_win(self.input_win)
    vim.api.nvim_win_set_cursor(self.input_win, { 1, 0 })
    vim.cmd("startinsert")
  end
end

function Surface:deactivate_input()
  if not self.active then
    return
  end
  self.active = false
  local mode = vim.fn.mode():sub(1, 1)
  if mode == "i" or mode == "R" then
    pcall(vim.cmd, "stopinsert")
  end

  if vim.api.nvim_buf_is_valid(self.input_buf) then
    vim.bo[self.input_buf].modifiable = true
    pcall(vim.api.nvim_buf_set_lines, self.input_buf, 0, -1, false, { "" })
    vim.bo[self.input_buf].modified = false
    vim.bo[self.input_buf].modifiable = false
  end

  self:unmap_focus()

  if vim.api.nvim_win_is_valid(self.info_win) then
    pcall(vim.api.nvim_set_current_win, self.info_win)
  end
end

---@return string
function Surface:input_text()
  if not vim.api.nvim_buf_is_valid(self.input_buf) then
    return ""
  end
  return vim.api.nvim_buf_get_lines(self.input_buf, 0, 1, false)[1] or ""
end

function Surface:close()
  if self.closed then
    return
  end
  self.closed = true
  self:unmap_focus()

  if self.input_win and vim.api.nvim_win_is_valid(self.input_win) then
    pcall(vim.api.nvim_win_close, self.input_win, true)
  end
  if self.input_buf and vim.api.nvim_buf_is_valid(self.input_buf) then
    pcall(vim.api.nvim_buf_delete, self.input_buf, { force = true })
  end

  if
    self.info_win
    and vim.api.nvim_win_is_valid(self.info_win)
    and self.info_buf
    and vim.api.nvim_buf_is_valid(self.info_buf)
  then
    if vim.api.nvim_win_get_buf(self.info_win) == self.info_buf then
      if self.previous_buf and vim.api.nvim_buf_is_valid(self.previous_buf) then
        pcall(vim.api.nvim_win_set_buf, self.info_win, self.previous_buf)
        if self.previous_view then
          pcall(vim.api.nvim_win_call, self.info_win, function()
            vim.fn.winrestview(self.previous_view)
          end)
        end
      end
    end
  end

  if self.info_buf and vim.api.nvim_buf_is_valid(self.info_buf) then
    pcall(vim.api.nvim_buf_delete, self.info_buf, { force = true })
  end

  if self.statusline_group then
    pcall(vim.api.nvim_del_augroup_by_id, self.statusline_group)
  end
  pcall(function()
    vim.o.laststatus = self.previous_laststatus
  end)

  if self.previous_win and vim.api.nvim_win_is_valid(self.previous_win) then
    pcall(vim.api.nvim_set_current_win, self.previous_win)
  end
end

M.Surface = Surface

return M
