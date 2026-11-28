local M = {}

local suites = {}
local current_suite

---@param name string
---@param fn fun()
function M.describe(name, fn)
  local suite = {
    name = name,
    tests = {},
    before_each = {},
    after_each = {},
  }
  table.insert(suites, suite)

  local previous = current_suite
  current_suite = suite
  local ok, err = xpcall(fn, debug.traceback)
  current_suite = previous

  if not ok then
    suite.definition_error = err
  end
end

---@param name string
---@param fn fun()
function M.it(name, fn)
  assert(current_suite, "it() must be called inside describe()")
  table.insert(current_suite.tests, { name = name, fn = fn })
end

---@param fn fun()
function M.before_each(fn)
  assert(current_suite, "before_each() must be called inside describe()")
  table.insert(current_suite.before_each, fn)
end

---@param fn fun()
function M.after_each(fn)
  assert(current_suite, "after_each() must be called inside describe()")
  table.insert(current_suite.after_each, fn)
end

local function run_hooks(hooks)
  for _, hook in ipairs(hooks) do
    hook()
  end
end

---Run every registered test and report failures.
---@return boolean
function M.run()
  local failures = {}
  local passed = 0

  for _, suite in ipairs(suites) do
    io.write("• " .. suite.name .. "\n")

    if suite.definition_error then
      io.write("  FAIL <definition>\n")
      table.insert(
        failures,
        { suite = suite.name, test = "<definition>", err = suite.definition_error }
      )
    else
      for _, test in ipairs(suite.tests) do
        local ok, err = xpcall(function()
          run_hooks(suite.before_each)
          test.fn()
        end, debug.traceback)

        local after_ok, after_err = xpcall(function()
          run_hooks(suite.after_each)
        end, debug.traceback)

        if ok and after_ok then
          passed = passed + 1
          io.write("  ok   " .. test.name .. "\n")
        else
          io.write("  FAIL " .. test.name .. "\n")
          table.insert(failures, {
            suite = suite.name,
            test = test.name,
            err = ok and after_err or err,
          })
        end
      end
    end
  end

  for _, failure in ipairs(failures) do
    io.write(("\n%s :: %s\n%s\n"):format(failure.suite, failure.test, failure.err))
  end

  io.write(("\n%d passed, %d failed\n"):format(passed, #failures))
  return #failures == 0
end

return M
