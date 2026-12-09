local protocol = require("polkit.protocol")

local M = {}

---@class polkit.SessionDeps
---@field render polkit.Renderer
---@field send fun(message: table)
---@field read_input fun(prompt: string, secret: boolean, on_done: fun(value: string?), on_change: fun(text: string)?)
---@field cancel fun(id: string)
---@field finish fun()

---@class polkit.Session
---@field private deps polkit.SessionDeps
local Session = {}
Session.__index = Session

---Create the protocol state machine for one UI session.
---
---The session owns message interpretation and the identity/prompt exchange.
---Socket transport, rendering and process lifetime stay in the client.
---@param deps polkit.SessionDeps
---@return polkit.Session
function M.new(deps)
  return setmetatable({ deps = deps }, Session)
end

---@param message table
function Session:_auth_request(message)
  local render = self.deps.render
  render:set_request(message)

  local identities = message.identities or {}
  if #identities == 0 then
    render:set_done("error", "the daemon offered no identities")
    self.deps.finish()
    return
  end

  local identity = identities[1]
  if #identities == 1 then
    render:set_identity(identity)
    self.deps.send({
      type = "select_identity",
      id = message.id,
      uid = identity.uid,
    })
    return
  end

  self.deps.read_input("Authenticate as [1]: ", false, function(choice)
    render:clear_input()
    if choice == nil then
      self.deps.cancel(message.id)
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
      id = message.id,
      uid = identity.uid,
    })
  end, function(text)
    render:set_input(text)
  end)
end

---@param message table
function Session:_prompt(message)
  local render = self.deps.render

  self.deps.read_input(message.text, not message.echo, function(value)
    render:clear_input()
    if value == nil then
      self.deps.cancel(message.id)
      return
    end

    self.deps.send({
      type = "respond",
      id = message.id,
      value = protocol.encode_secret(value),
    })
    render:set_info("Waiting for authentication…")
  end, function(text)
    render:set_input(text)
  end)
end

---Handle one decoded daemon message.
---@param message table
function Session:handle(message)
  local render = self.deps.render

  if message.type == "auth_request" then
    self:_auth_request(message)
  elseif message.type == "prompt" then
    self:_prompt(message)
  elseif message.type == "info" then
    render:set_info(message.text)
  elseif message.type == "error" then
    render:set_error(message.text, message.attempt, message.max_attempts)
  elseif message.type == "cancel_request" then
    render:set_done("cancelled", message.reason)
    self.deps.finish()
  elseif message.type == "done" then
    render:set_done(message.result, message.message)
    self.deps.finish()
  end
end

return M
