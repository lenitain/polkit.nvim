local M = {}

---@param value any
---@param expected string
---@param path string
---@param optional boolean?
---@return string?
local function check_type(value, expected, path, optional)
  if value == nil and optional then
    return nil
  end
  if type(value) ~= expected then
    return string.format("%s must be a %s, got %s", path, expected, type(value))
  end
  return nil
end

---@param value table
---@param path string
---@return string?
local function check_string_map(value, path)
  for key, item in pairs(value) do
    if type(key) ~= "string" or type(item) ~= "string" then
      return path .. " must map strings to strings"
    end
  end
  return nil
end

---@param message table
---@return string?
local function validate_auth_request(message)
  local err = check_type(message.id, "string", "auth_request.id")
  if err then
    return err
  end

  err = check_type(message.identities, "table", "auth_request.identities")
  if err then
    return err
  end

  for index, identity in ipairs(message.identities) do
    local path = string.format("auth_request.identities[%d]", index)
    err = check_type(identity, "table", path)
    if err then
      return err
    end
    err = check_type(identity.kind, "string", path .. ".kind")
    if err then
      return err
    end
    err = check_type(identity.uid, "number", path .. ".uid")
    if err then
      return err
    end
    err = check_type(identity.username, "string", path .. ".username", true)
    if err then
      return err
    end
  end

  err = check_type(message.action, "table", "auth_request.action", true)
  if err then
    return err
  end
  if message.action then
    for _, field in ipairs({ "id", "message", "icon_name" }) do
      err = check_type(message.action[field], "string", "auth_request.action." .. field, true)
      if err then
        return err
      end
    end
  end

  err = check_type(message.details, "table", "auth_request.details", true)
  if err then
    return err
  end
  if message.details then
    err = check_string_map(message.details, "auth_request.details")
    if err then
      return err
    end
  end

  for _, field in ipairs({ "caller", "subject" }) do
    err = check_type(message[field], "table", "auth_request." .. field, true)
    if err then
      return err
    end
  end

  for _, field in ipairs({ "attempt", "max_attempts", "pending" }) do
    err = check_type(message[field], "number", "auth_request." .. field, true)
    if err then
      return err
    end
  end

  return nil
end

---@param message table
---@return string?
local function validate_prompt(message)
  local err = check_type(message.id, "string", "prompt.id")
  if err then
    return err
  end
  err = check_type(message.text, "string", "prompt.text")
  if err then
    return err
  end
  err = check_type(message.echo, "boolean", "prompt.echo")
  if err then
    return err
  end
  for _, field in ipairs({ "attempt", "max_attempts" }) do
    err = check_type(message[field], "number", "prompt." .. field, true)
    if err then
      return err
    end
  end
  return nil
end

---@param message table
---@param kind string
---@return string?
local function validate_text(message, kind)
  local err = check_type(message.id, "string", kind .. ".id")
  if err then
    return err
  end
  err = check_type(message.text, "string", kind .. ".text")
  if err then
    return err
  end
  for _, field in ipairs({ "attempt", "max_attempts" }) do
    err = check_type(message[field], "number", kind .. "." .. field, true)
    if err then
      return err
    end
  end
  return nil
end

---@param message table
---@return string?
local function validate_done(message)
  local err = check_type(message.id, "string", "done.id")
  if err then
    return err
  end
  err = check_type(message.result, "string", "done.result")
  if err then
    return err
  end
  local results = { success = true, failure = true, cancelled = true, error = true }
  if not results[message.result] then
    return "done.result must be success, failure, cancelled or error"
  end
  return check_type(message.message, "string", "done.message", true)
end

---Validate one decoded daemon message.
---Unknown message types are left to the session, which ignores them for
---forward compatibility.
---@param message table
---@return string?
function M.message(message)
  if type(message) ~= "table" then
    return "message must be an object, got " .. type(message)
  end

  local kind = message.type
  if type(kind) ~= "string" then
    return "message.type must be a string"
  end

  if kind == "auth_request" then
    return validate_auth_request(message)
  elseif kind == "prompt" then
    return validate_prompt(message)
  elseif kind == "info" or kind == "error" then
    return validate_text(message, kind)
  elseif kind == "cancel_request" then
    local err = check_type(message.id, "string", "cancel_request.id")
    if err then
      return err
    end
    return check_type(message.reason, "string", "cancel_request.reason", true)
  elseif kind == "done" then
    return validate_done(message)
  end

  return nil
end

return M
