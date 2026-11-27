local M = {}

M.VERSION = 1

function M.encode(message)
  return vim.json.encode(message)
end

function M.decode(line)
  return vim.json.decode(line, { luanil = { object = true, array = true } })
end

function M.encode_secret(value)
  return vim.base64.encode(value)
end

function M.decode_secret(value)
  return vim.base64.decode(value)
end

return M
