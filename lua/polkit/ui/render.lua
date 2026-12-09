local buffer = require("polkit.ui.buffer")
local highlights = require("polkit.ui.highlights")

local M = {}
local ns = highlights.namespace()

---@class polkit.RenderState
---@field request table?
---@field identity table?
---@field display polkit.Config?
---@field status string?
---@field status_hl string?
---@field done string?
---@field done_hl string?
---@field input string?

---@class polkit.RenderModel
---@field lines string[]
---@field highlights table<integer, table>
---@field input_line integer?

---@param value any
---@return boolean
local function is_null(value)
  return value == nil or value == vim.NIL
end

---@param info table?
---@return string?
local function command_line(info)
  if is_null(info) then
    return nil
  end
  ---@cast info table

  local cmdline = info.cmdline
  if is_null(cmdline) then
    cmdline = {}
  end
  ---@cast cmdline string[]

  local text = table.concat(cmdline, " ")
  if text == "" then
    text = info.exe or info.comm or "?"
  end

  local pid = info.pid
  if is_null(pid) then
    return text
  end
  ---@cast pid integer

  return string.format("%s (pid %d)", text, pid)
end

---@param identity table
---@param show_kind boolean
---@return string
local function identity_label(identity, show_kind)
  if show_kind and type(identity.kind) == "string" and identity.kind ~= "" then
    return string.format("%s (uid %d, %s)", identity.username or "?", identity.uid, identity.kind)
  end
  return string.format("%s (uid %d)", identity.username or "?", identity.uid)
end

---@param label string
---@param info table?
---@param display polkit.Config
---@return table[]
local function process_lines(label, info, display)
  local result = {}
  local text = command_line(info)
  if not text then
    return result
  end
  ---@cast info table

  result[#result + 1] = { label .. ": " .. text, "PolkitMuted" }

  if display.show_cwd and type(info.cwd) == "string" and info.cwd ~= "" then
    result[#result + 1] = { "  cwd: " .. info.cwd, "PolkitMuted" }
  end

  if display.show_parents and type(info.parents) == "table" then
    for _, parent in ipairs(info.parents) do
      local parent_text = command_line(parent)
      if parent_text then
        result[#result + 1] = { "  parent: " .. parent_text, "PolkitMuted" }
      end
    end
  end

  return result
end

---Build the buffer content for one renderer state.
---
---This is the presentation model without a buffer, so line layout and
---highlight selection can be tested without opening a window.
---@param state polkit.RenderState
---@return polkit.RenderModel
function M.build(state)
  local lines = {}
  local highlights = {}

  ---@param text string
  ---@param hl string?
  local function push(text, hl)
    lines[#lines + 1] = text
    if hl then
      highlights[#highlights + 1] = { #lines - 1, hl }
    end
  end

  local request = state.request
  if not request then
    return { lines = lines, highlights = highlights }
  end

  local display = state.display or {}
  local action = is_null(request.action) and {} or request.action
  local first_block = true

  ---Separate rendered sections with one blank line.
  local function begin_block()
    if not first_block then
      push("")
    end
    first_block = false
  end

  if display.show_title ~= false then
    begin_block()
    push("Authentication Required", "PolkitTitle")
  end

  local message = action.message or ""
  if display.show_message ~= false and message ~= "" then
    begin_block()
    for line in (message .. "\n"):gmatch("(.-)\n") do
      push(line)
    end
  end

  local show_action = display.show_action_id ~= false
  local show_request = display.show_request_id and not is_null(request.id)
  if show_action or show_request then
    begin_block()
    if show_action then
      push("Action: " .. (action.id or ""), "PolkitLabel")
    end
    if show_request then
      push("Request: " .. tostring(request.id), "PolkitMuted")
    end
  end

  local process = {}
  if display.show_caller ~= false then
    vim.list_extend(process, process_lines("Caller", request.caller, display))
  end
  if display.show_subject ~= false then
    vim.list_extend(process, process_lines("Subject", request.subject, display))
  end
  if #process > 0 then
    begin_block()
    for _, item in ipairs(process) do
      push(item[1], item[2])
    end
  end

  local details = is_null(request.details) and {} or request.details
  local keys = vim.tbl_keys(details)
  table.sort(keys)
  if display.show_details ~= false and #keys > 0 then
    begin_block()
    push("Details", "PolkitLabel")
    for _, key in ipairs(keys) do
      push("  " .. key .. " = " .. tostring(details[key]), "PolkitMuted")
    end
  end

  if display.show_identities ~= false then
    begin_block()
    push("Authenticate as", "PolkitLabel")
    local identities = is_null(request.identities) and {} or request.identities
    for _, identity in ipairs(identities) do
      local prefix = state.identity and state.identity.uid == identity.uid and "* " or "  "
      push(prefix .. identity_label(identity, display.show_identity_kind), "PolkitValue")
    end
  end

  local attempt = request.attempt or 1
  local max_attempts = request.max_attempts or 3
  local show_attempt = display.show_attempt ~= false
  local show_pending = display.show_pending ~= false and (request.pending or 0) > 0
  if show_attempt or show_pending then
    begin_block()
    if show_attempt then
      push(string.format("Attempt %d/%d", attempt, max_attempts), "PolkitMuted")
    end
    if show_pending then
      push(string.format("%d more request(s) waiting", request.pending), "PolkitMuted")
    end
  end

  if state.status then
    begin_block()
    push(state.status, state.status_hl)
  end

  if state.done then
    begin_block()
    push(state.done, state.done_hl or "PolkitInfo")
  end

  local input_line
  if state.input then
    begin_block()
    push(state.input, "PolkitPrompt")
    input_line = #lines
    push("")
    push("i insert · Enter submit · Esc normal · q cancel", "PolkitPrompt")
  end

  return { lines = lines, highlights = highlights, input_line = input_line }
end

---@class polkit.Renderer : polkit.RenderState
---@field buf integer
---@field win integer
---@field previous_buf integer
local Renderer = {}
Renderer.__index = Renderer

---Create a scratch buffer and switch the current window to it.
---@param display polkit.Config?
---@return polkit.Renderer
function M.new(display)
  highlights.define()
  local handle = buffer.create()

  return setmetatable({
    buf = handle.buf,
    win = handle.win,
    previous_buf = handle.previous_buf,
    request = nil,
    display = display or {},
    status = nil,
    status_hl = "PolkitMuted",
    identity = nil,
    done = nil,
    done_hl = nil,
    input = nil,
  }, Renderer)
end

function Renderer:render()
  if not self.buf or not vim.api.nvim_buf_is_valid(self.buf) then
    return
  end

  local model = M.build(self)

  vim.bo[self.buf].modifiable = true
  vim.api.nvim_buf_set_lines(self.buf, 0, -1, false, model.lines)
  vim.bo[self.buf].modifiable = false

  vim.api.nvim_buf_clear_namespace(self.buf, ns, 0, -1)
  for _, highlight in ipairs(model.highlights) do
    vim.api.nvim_buf_add_highlight(self.buf, ns, highlight[2], highlight[1], 0, -1)
  end

  if model.input_line and vim.api.nvim_win_is_valid(self.win) then
    local text = model.lines[model.input_line] or ""
    pcall(vim.api.nvim_win_set_cursor, self.win, { model.input_line, #text })
  end
end

---@param request table
function Renderer:set_request(request)
  self.request = request
  self.identity = nil
  self.status = nil
  self.done = nil
  self.input = nil
  self:render()
end

---@param attempt integer?
---@param max_attempts integer?
function Renderer:set_attempt(attempt, max_attempts)
  if not self.request then
    return
  end

  if not is_null(attempt) then
    self.request.attempt = attempt
  end
  if not is_null(max_attempts) then
    self.request.max_attempts = max_attempts
  end
  self:render()
end

---@param identity table
function Renderer:set_identity(identity)
  self.identity = identity
  self:render()
end

---@param text string
function Renderer:set_info(text)
  self.status = text
  self.status_hl = "PolkitInfo"
  self:render()
end

---@param text string
---@param attempt integer?
---@param max_attempts integer?
function Renderer:set_error(text, attempt, max_attempts)
  self.status = text
  self.status_hl = "PolkitError"
  if self.request then
    self.request.attempt = attempt or self.request.attempt
    self.request.max_attempts = max_attempts or self.request.max_attempts
  end
  self:render()
end

---@param result string?
---@param message string?
function Renderer:set_done(result, message)
  local labels = {
    success = "Authenticated",
    failure = "Authentication failed",
    cancelled = "Authentication cancelled",
    error = "Authentication error",
  }
  self.done = labels[result] or tostring(result or "unknown")
  self.done_hl = result == "success" and "PolkitInfo" or "PolkitError"
  self.input = nil
  if message and message ~= vim.NIL and message ~= "" then
    self.done = self.done .. ": " .. message
  end
  self:render()
end

---Show the prompt and the current input display as the last line.
---@param text string
function Renderer:set_input(text)
  self.input = text
  self:render()
end

function Renderer:clear_input()
  self.input = nil
  self:render()
end

function Renderer:close()
  buffer.close(self)
end

M.Renderer = Renderer

return M
