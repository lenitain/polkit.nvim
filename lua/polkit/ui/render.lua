local surface = require("polkit.ui.surface")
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
---@field input_prompt string?

---@class polkit.RenderModel
---@field lines string[]
---@field highlights table<integer, table>

---@param value any
---@return boolean
local function is_null(value)
  return value == nil or value == vim.NIL
end

---@param info table
---@return string
local function command_text(info)
  local cmdline = info.cmdline
  if is_null(cmdline) then
    cmdline = {}
  end
  ---@cast cmdline string[]

  local text = table.concat(cmdline, " ")
  if text == "" then
    text = info.exe or info.comm or "?"
  end
  return text
end

---@param info table?
---@return string?
local function command_line(info)
  if is_null(info) then
    return nil
  end
  ---@cast info table

  local text = command_text(info)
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
---@param push fun(text: string, hl: string)
local function process_lines(label, info, display, push)
  local text = command_line(info)
  if not text then
    return
  end
  ---@cast info table

  push(label .. ": " .. text, "PolkitMuted")

  if display.show_cwd and type(info.cwd) == "string" and info.cwd ~= "" then
    push("  cwd: " .. info.cwd, "PolkitMuted")
  end

  if display.show_parents and type(info.parents) == "table" then
    for _, parent in ipairs(info.parents) do
      local parent_text = command_line(parent)
      if parent_text then
        push("  parent: " .. parent_text, "PolkitMuted")
      end
    end
  end
end

---Keep only the process fields that `process_lines` can read. The joined
---command text replaces the cmdline array, so a later render does not join it
---again and the decoded parent chain can be released.
---@param info table?
---@param display polkit.Config
---@return table?
local function compact_process(info, display)
  if is_null(info) or type(info) ~= "table" then
    return nil
  end

  local compact = { cmdline = { command_text(info) } }
  local pid = info.pid
  if not is_null(pid) then
    compact.pid = pid
  end

  if display.show_cwd and type(info.cwd) == "string" and info.cwd ~= "" then
    compact.cwd = info.cwd
  end

  if display.show_parents and type(info.parents) == "table" then
    local parents = {}
    for _, parent in ipairs(info.parents) do
      if not is_null(parent) and type(parent) == "table" then
        local item = { cmdline = { command_text(parent) } }
        if not is_null(parent.pid) then
          item.pid = parent.pid
        end
        parents[#parents + 1] = item
      end
    end
    if #parents > 0 then
      compact.parents = parents
    end
  end

  return compact
end

---Project a decoded auth request onto the fields the configured display can
---read. `M.build` produces the same model from the projection; the unused
---action fields and the caller/subject trees become collectible.
---@param request table?
---@param display polkit.Config
---@return table?
local function compact_request(request, display)
  if type(request) ~= "table" then
    return nil
  end

  local compact = {}

  if display.show_request_id and not is_null(request.id) then
    compact.id = request.id
  end

  local action = request.action
  if type(action) == "table" then
    local projected = {}
    if display.show_message ~= false and not is_null(action.message) then
      projected.message = action.message
    end
    if display.show_action_id ~= false and not is_null(action.id) then
      projected.id = action.id
    end
    if next(projected) then
      compact.action = projected
    end
  end

  if display.show_caller ~= false then
    compact.caller = compact_process(request.caller, display)
  end
  if display.show_subject ~= false then
    compact.subject = compact_process(request.subject, display)
  end

  if display.show_details ~= false and type(request.details) == "table" then
    compact.details = request.details
  end

  if display.show_identities ~= false and type(request.identities) == "table" then
    local identities = {}
    for index, identity in ipairs(request.identities) do
      if type(identity) == "table" then
        local item = { uid = identity.uid }
        if not is_null(identity.username) then
          item.username = identity.username
        end
        if display.show_identity_kind and not is_null(identity.kind) then
          item.kind = identity.kind
        end
        identities[index] = item
      end
    end
    compact.identities = identities
  end

  if not is_null(request.attempt) then
    compact.attempt = request.attempt
  end
  if not is_null(request.max_attempts) then
    compact.max_attempts = request.max_attempts
  end
  if not is_null(request.pending) then
    compact.pending = request.pending
  end

  return compact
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

  local action_id = is_null(action.id) and "" or tostring(action.id)
  local request_id = is_null(request.id) and "" or tostring(request.id)
  local show_action = display.show_action_id ~= false and action_id ~= ""
  local show_request = display.show_request_id and request_id ~= ""
  if show_action or show_request then
    begin_block()
    if show_action then
      push("Action: " .. action_id, "PolkitLabel")
    end
    if show_request then
      push("Request: " .. request_id, "PolkitMuted")
    end
  end

  local process_started = false
  ---@param text string
  ---@param hl string
  local function push_process(text, hl)
    if not process_started then
      begin_block()
      process_started = true
    end
    push(text, hl)
  end

  if display.show_caller ~= false then
    process_lines("Caller", request.caller, display, push_process)
  end
  if display.show_subject ~= false then
    process_lines("Subject", request.subject, display, push_process)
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

  if state.input_prompt ~= nil then
    begin_block()
    if state.input_prompt ~= "" then
      push(state.input_prompt, "PolkitPrompt")
    end
  end

  return { lines = lines, highlights = highlights }
end

---@class polkit.Renderer : polkit.RenderState
---@field buf integer
---@field win integer
---@field previous_buf integer
---@field surface polkit.Surface
local Renderer = {}
Renderer.__index = Renderer

---Create the information surface and the response surface.
---@param display polkit.Config?
---@return polkit.Renderer
function M.new(display)
  highlights.define()
  local handle = surface.new()

  return setmetatable({
    buf = handle.info_buf,
    win = handle.info_win,
    previous_buf = handle.previous_buf,
    surface = handle,
    request = nil,
    display = display or {},
    status = nil,
    status_hl = "PolkitMuted",
    identity = nil,
    done = nil,
    done_hl = nil,
    input_prompt = nil,
  }, Renderer)
end

function Renderer:render()
  if not self.buf or not vim.api.nvim_buf_is_valid(self.buf) then
    return
  end

  local model = M.build(self)
  local cursor
  if vim.api.nvim_win_is_valid(self.win) then
    cursor = vim.api.nvim_win_get_cursor(self.win)
  end

  vim.bo[self.buf].modifiable = true
  vim.api.nvim_buf_set_lines(self.buf, 0, -1, false, model.lines)
  vim.bo[self.buf].modifiable = false
  -- The information buffer is a display. Keep it unmodified so `:q` closes
  -- the dialog without Vim's unsaved-changes prompt.
  vim.bo[self.buf].modified = false

  vim.api.nvim_buf_clear_namespace(self.buf, ns, 0, -1)
  for _, highlight in ipairs(model.highlights) do
    vim.api.nvim_buf_add_highlight(self.buf, ns, highlight[2], highlight[1], 0, -1)
  end

  if cursor and vim.api.nvim_win_is_valid(self.win) then
    local line = math.max(1, math.min(cursor[1], #model.lines))
    local text = model.lines[line] or ""
    pcall(vim.api.nvim_win_set_cursor, self.win, { line, math.min(cursor[2], #text) })
  end
end

---@param request table
function Renderer:set_request(request)
  -- Keep only the projected fields. The decoded daemon message can be
  -- collected while the dialog is still open.
  self.request = compact_request(request, self.display)
  self.identity = nil
  self.status = nil
  self.done = nil
  self.input_prompt = nil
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
  if type(identity) == "table" then
    self.identity = { uid = identity.uid }
  else
    self.identity = nil
  end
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
  self.input_prompt = nil
  self.surface:deactivate_input()
  if type(message) == "string" then
    local text = vim.trim(message)
    if text ~= "" then
      self.done = self.done .. ": " .. text
    end
  end
  self:render()
end

---Show the prompt label in the information buffer.
---@param prompt string?
function Renderer:set_prompt(prompt)
  self.input_prompt = prompt
  self:render()

  -- Keep the prompt label visible when the request information is longer than
  -- the window. The response buffer is focused separately by input.read.
  if prompt ~= nil and self.buf and vim.api.nvim_buf_is_valid(self.buf) then
    local lines = vim.api.nvim_buf_get_lines(self.buf, 0, -1, false)
    if vim.api.nvim_win_is_valid(self.win) then
      pcall(vim.api.nvim_win_set_cursor, self.win, { math.max(1, #lines), 0 })
    end
  end
end

---Compatibility wrapper for callers that only know the old API.
---@param prompt string
---@param _ string?
function Renderer:set_input(prompt, _)
  self:set_prompt(prompt)
end

function Renderer:clear_input()
  self:set_prompt(nil)
end

function Renderer:close()
  self.surface:close()
end

M.Renderer = Renderer

return M
