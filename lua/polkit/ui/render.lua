local M = {}

local ns = vim.api.nvim_create_namespace("polkit")

local function define_highlights()
  vim.api.nvim_set_hl(0, "PolkitTitle", { link = "Title", default = true })
  vim.api.nvim_set_hl(0, "PolkitLabel", { link = "Identifier", default = true })
  vim.api.nvim_set_hl(0, "PolkitValue", { link = "Normal", default = true })
  vim.api.nvim_set_hl(0, "PolkitError", { link = "ErrorMsg", default = true })
  vim.api.nvim_set_hl(0, "PolkitInfo", { link = "MoreMsg", default = true })
  vim.api.nvim_set_hl(0, "PolkitMuted", { link = "Comment", default = true })
  vim.api.nvim_set_hl(0, "PolkitPrompt", { link = "Question", default = true })
end

local Renderer = {}
Renderer.__index = Renderer

function M.new()
  define_highlights()
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].swapfile = false
  vim.bo[buf].undolevels = -1
  vim.bo[buf].modifiable = false
  vim.bo[buf].filetype = "polkit"
  local previous_buf = vim.api.nvim_get_current_buf()
  vim.api.nvim_win_set_buf(0, buf)

  return setmetatable({
    buf = buf,
    previous_buf = previous_buf,
    request = nil,
    status = nil,
    status_hl = "PolkitMuted",
    identity = nil,
    done = nil,
  }, Renderer)
end

local function is_null(value)
  return value == nil or value == vim.NIL
end

local function command_line(info)
  if is_null(info) then
    return nil
  end
  local cmdline = info.cmdline or {}
  local text = table.concat(cmdline, " ")
  if text == "" then
    text = info.exe or info.comm or "?"
  end
  return string.format("%s (pid %d)", text, info.pid)
end

local function identity_label(identity)
  return string.format("%s (uid %d)", identity.username or "?", identity.uid)
end

function Renderer:render()
  if not self.request then
    return
  end

  local lines = {}
  local highlights = {}

  local function push(text, hl)
    lines[#lines + 1] = text
    if hl then
      highlights[#highlights + 1] = { #lines - 1, hl }
    end
  end

  push("Authentication Required", "PolkitTitle")
  push("")

  local message = self.request.action.message or ""
  for line in (message .. "\n"):gmatch("(.-)\n") do
    push(line)
  end

  push("")
  push("Action: " .. (self.request.action.id or ""), "PolkitLabel")
  push("")

  local caller = command_line(self.request.caller)
  if caller then
    push("Caller: " .. caller, "PolkitMuted")
  end
  local subject = command_line(self.request.subject)
  if subject then
    push("Subject: " .. subject, "PolkitMuted")
  end

  local details = is_null(self.request.details) and {} or self.request.details
  local keys = vim.tbl_keys(details)
  table.sort(keys)
  if #keys > 0 then
    push("")
    push("Details", "PolkitLabel")
    for _, key in ipairs(keys) do
      push("  " .. key .. " = " .. tostring(details[key]), "PolkitMuted")
    end
  end

  push("")
  push("Authenticate as", "PolkitLabel")
  local identities = is_null(self.request.identities) and {} or self.request.identities
  for _, identity in ipairs(identities) do
    local prefix = self.identity and self.identity.uid == identity.uid and "* " or "  "
    push(prefix .. identity_label(identity), "PolkitValue")
  end

  local attempt = self.request.attempt or 1
  local max_attempts = self.request.max_attempts or 3
  push("")
  push(string.format("Attempt %d/%d", attempt, max_attempts), "PolkitMuted")
  if (self.request.pending or 0) > 0 then
    push(string.format("%d more request(s) waiting", self.request.pending), "PolkitMuted")
  end

  if self.status then
    push("")
    push(self.status, self.status_hl)
  end

  if self.done then
    push("")
    push(self.done, self.done_hl or "PolkitInfo")
  end

  push("")
  push("Enter submit · Esc cancel", "PolkitPrompt")

  vim.bo[self.buf].modifiable = true
  vim.api.nvim_buf_set_lines(self.buf, 0, -1, false, lines)
  vim.bo[self.buf].modifiable = false
  vim.api.nvim_buf_clear_namespace(self.buf, ns, 0, -1)
  for _, highlight in ipairs(highlights) do
    vim.api.nvim_buf_add_highlight(self.buf, ns, highlight[2], highlight[1], 0, -1)
  end
end

function Renderer:set_request(request)
  self.request = request
  self.identity = nil
  self.status = nil
  self.done = nil
  self:render()
end

function Renderer:set_identity(identity)
  self.identity = identity
  self:render()
end

function Renderer:set_info(text)
  self.status = text
  self.status_hl = "PolkitInfo"
  self:render()
end

function Renderer:set_error(text, attempt, max_attempts)
  self.status = text
  self.status_hl = "PolkitError"
  if self.request then
    self.request.attempt = attempt or self.request.attempt
    self.request.max_attempts = max_attempts or self.request.max_attempts
  end
  self:render()
end

function Renderer:set_done(result, message)
  local labels = {
    success = "Authenticated",
    failure = "Authentication failed",
    cancelled = "Authentication cancelled",
    error = "Authentication error",
  }
  self.done = labels[result] or result
  self.done_hl = result == "success" and "PolkitInfo" or "PolkitError"
  if message and message ~= vim.NIL and message ~= "" then
    self.done = self.done .. ": " .. message
  end
  self:render()
end

function Renderer:set_prompt(text)
  self.status = text
  self.status_hl = "PolkitPrompt"
  self:render()
end

function Renderer:close()
  if self.buf and vim.api.nvim_buf_is_valid(self.buf) then
    if self.previous_buf and vim.api.nvim_buf_is_valid(self.previous_buf) then
      pcall(vim.api.nvim_win_set_buf, 0, self.previous_buf)
    end
    pcall(vim.api.nvim_buf_delete, self.buf, { force = true })
  end
end

M.Renderer = Renderer

return M
