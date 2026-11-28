local M = {}

---@param message string
local function fail(message)
  error(message, 3)
end

---@param value any
---@return string
local function inspect(value)
  return vim.inspect(value)
end

M.are = {}

---@param expected any
---@param actual any
---@param message string?
function M.are.same(expected, actual, message)
  if not vim.deep_equal(expected, actual) then
    fail(
      (message or "values differ")
        .. "\nexpected: "
        .. inspect(expected)
        .. "\nactual:   "
        .. inspect(actual)
    )
  end
end

---@param expected any
---@param actual any
---@param message string?
function M.are.equal(expected, actual, message)
  if expected ~= actual then
    fail(
      (message or "values differ")
        .. "\nexpected: "
        .. inspect(expected)
        .. "\nactual:   "
        .. inspect(actual)
    )
  end
end

M.same = M.are.same
M.equal = M.are.equal

---@param value any
---@param message string?
function M.is_nil(value, message)
  if value ~= nil then
    fail((message or "expected nil") .. ", got " .. inspect(value))
  end
end

---@param value any
---@param message string?
function M.is_true(value, message)
  if value ~= true then
    fail((message or "expected true") .. ", got " .. inspect(value))
  end
end

---@param fn fun()
---@param message string?
function M.has_error(fn, message)
  local ok = pcall(fn)
  if ok then
    fail(message or "expected the function to raise an error")
  end
end

return M
