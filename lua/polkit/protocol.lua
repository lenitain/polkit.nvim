local M = {}

M.VERSION = 1

local DECODE_OPTIONS = { luanil = { object = true, array = true } }

---Encode one protocol message as a JSON line body.
---@param message table
---@return string
function M.encode(message)
  return vim.json.encode(message)
end

---Decode one JSON line body.
---
---`luanil` turns JSON null into Lua nil, so callers can test optional fields
---with a plain nil check. Messages are not persisted, so distinguishing a
---missing key from a null value has no meaning here.
---@param line string
---@return table
function M.decode(line)
  return vim.json.decode(line, DECODE_OPTIONS)
end

---Encode arbitrary bytes for the `respond` message.
---@param value string
---@return string
function M.encode_secret(value)
  return vim.base64.encode(value)
end

---Decode a `respond` value.
---@param value string
---@return string
function M.decode_secret(value)
  return vim.base64.decode(value)
end

return M
