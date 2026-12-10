local protocol = require("polkit.protocol")
local validate = require("polkit.validate")

local M = {}

---Read one response line. `prompt` is a label shown on its own line;
---`on_change` receives the prompt and the current display.
---@alias polkit.ReadInput fun(prompt: string, secret: boolean, on_done: fun(value: string?), on_change: fun(prompt: string, text: string)?)

---@class polkit.SessionDeps
---@field render polkit.Renderer
---@field display polkit.Config?
---@field send fun(message: table)
---@field read_input polkit.ReadInput
---@field cancel fun(id: string)
---@field finish fun()

---@class polkit.Session
---@field private deps polkit.SessionDeps
---@field private display polkit.Config
---@field private hooks polkit.Hooks
---@field private current_id string?
---@field private cancelled boolean
---@field private closed boolean
local Session = {}
Session.__index = Session

---Prompts are labels on their own line. Drop trailing whitespace so PAM's
---formatting does not change the layout; an empty prompt stays empty.
---@param text string
---@return string
local function prompt_label(text)
  return (text:gsub("%s+$", ""))
end

---Create the protocol state machine for one UI session.
---
---The session owns message interpretation and the identity/prompt exchange.
---Socket transport, rendering and process lifetime stay in the client.
---@param deps polkit.SessionDeps
---@return polkit.Session
function M.new(deps)
  local hooks = (deps.display and deps.display.hooks) or {}
  return setmetatable({
    deps = deps,
    display = deps.display or {},
    current_id = nil,
    cancelled = false,
    closed = false,
    hooks = {
      on_request = hooks.on_request or function() end,
      on_prompt = hooks.on_prompt or function() end,
      on_done = hooks.on_done or function() end,
    },
  }, Session)
end

---Cancel the current request.
---
---This works both while input is being read and while the daemon is running
---the PAM conversation, so the UI can dismiss the dialog at any point.
function Session:cancel()
  if self.closed or self.cancelled or not self.current_id then
    return
  end

  self.cancelled = true
  self:_hook("on_done", "cancelled", "the user cancelled authentication")
  self.deps.cancel(self.current_id)
end

---@param name string
function Session:_hook(name, ...)
  local ok, err = pcall(self.hooks[name], ...)
  if not ok then
    vim.notify("polkit: " .. name .. " hook failed: " .. tostring(err), vim.log.levels.WARN)
  end
end

---@param result string
---@param message string?
function Session:_finish(result, message)
  self.closed = true
  self.current_id = nil
  self.deps.render:set_done(result, message)
  self:_hook("on_done", result, message)
  self.deps.finish()
end

---@param message table
function Session:_auth_request(message)
  local render = self.deps.render
  render:set_request(message)
  self:_hook("on_request", message)

  local identities = message.identities or {}
  local id = message.id
  if #identities == 0 then
    self:_finish("error", "the daemon offered no identities")
    return
  end

  local identity = identities[1]
  if #identities == 1 then
    render:set_identity(identity)
    self.deps.send({
      type = "select_identity",
      id = id,
      uid = identity.uid,
    })
    return
  end

  self.deps.read_input(prompt_label("Authenticate as [1]:"), false, function(choice)
    render:clear_input()
    if choice == nil then
      self:cancel()
      return
    end

    local index = tonumber(choice) or 1
    if index < 1 or index > #identities then
      index = 1
    end
    identity = identities[index]

    render:set_identity(identity)
    self.deps.send({
      type = "select_identity",
      id = id,
      uid = identity.uid,
    })
  end, function(prompt, text)
    render:set_input(prompt, text)
  end)
end

---@param message table
function Session:_prompt(message)
  local render = self.deps.render

  if self.display.use_prompt_attempt then
    render:set_attempt(message.attempt, message.max_attempts)
  end
  self:_hook("on_prompt", message)

  local id = message.id
  local secret = not message.echo
  self.deps.read_input(prompt_label(message.text), secret, function(value)
    render:clear_input()
    if value == nil then
      self:cancel()
      return
    end

    self.deps.send({
      type = "respond",
      id = id,
      value = protocol.encode_secret(value),
    })
    render:set_info("Waiting for authentication…")
  end, function(prompt, text)
    render:set_input(prompt, text)
  end)
end

---Handle one decoded daemon message.
---@param message table
function Session:handle(message)
  local render = self.deps.render

  local invalid = validate.message(message)
  if invalid then
    self:_finish("error", "invalid daemon message: " .. invalid)
    return
  end

  if type(message.id) == "string" then
    self.current_id = message.id
  end

  if message.type == "auth_request" then
    self:_auth_request(message)
  elseif message.type == "prompt" then
    self:_prompt(message)
  elseif message.type == "info" then
    render:set_info(message.text)
  elseif message.type == "error" then
    render:set_error(message.text, message.attempt, message.max_attempts)
  elseif message.type == "cancel_request" then
    self:_finish("cancelled", message.reason)
  elseif message.type == "done" then
    self:_finish(message.result, message.message)
  end
end

return M
