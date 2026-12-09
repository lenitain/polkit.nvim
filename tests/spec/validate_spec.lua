local assert = require("tests.assert")
local validate = require("polkit.validate")

local function auth_request(overrides)
  local base = {
    type = "auth_request",
    id = "1-1",
    action = {
      id = "org.freedesktop.policykit.exec",
      message = "Authentication is required",
      icon_name = "",
    },
    details = { ["polkit.caller-pid"] = "1234" },
    caller = { pid = 1234, cmdline = { "pkexec", "true" } },
    subject = nil,
    identities = { { kind = "unix-user", uid = 1000, username = "lenitain" } },
    attempt = 1,
    max_attempts = 3,
    pending = 0,
  }
  return vim.tbl_extend("force", base, overrides or {})
end

describe("validate", function()
  it("accepts a valid auth request", function()
    assert.is_nil(validate.message(auth_request()))
  end)

  it("rejects malformed auth request fields", function()
    local missing = auth_request()
    missing.identities = nil
    assert.are.equal("auth_request.identities must be a table, got nil", validate.message(missing))

    assert.are.equal(
      "auth_request.identities[1].uid must be a number, got string",
      validate.message(auth_request({ identities = { { kind = "unix-user", uid = "1000" } } }))
    )

    assert.are.equal(
      "auth_request.details must map strings to strings",
      validate.message(auth_request({ details = { key = 1 } }))
    )
  end)

  it("accepts protocol messages", function()
    assert.is_nil(
      validate.message({ type = "prompt", id = "1-1", text = "Password:", echo = false })
    )
    assert.is_nil(validate.message({ type = "info", id = "1-1", text = "Press Enter" }))
    assert.is_nil(validate.message({ type = "error", id = "1-1", text = "Failure", attempt = 2 }))
    assert.is_nil(validate.message({ type = "cancel_request", id = "1-1", reason = "superseded" }))
    assert.is_nil(validate.message({ type = "done", id = "1-1", result = "success" }))
  end)

  it("rejects an invalid done result", function()
    assert.are.equal(
      "done.result must be success, failure, cancelled or error",
      validate.message({ type = "done", id = "1-1", result = "finished" })
    )
  end)

  it("rejects non-objects and missing types", function()
    assert.are.equal("message must be an object, got string", validate.message("hello"))
    assert.are.equal("message.type must be a string", validate.message({}))
  end)

  it("ignores unknown message types", function()
    assert.is_nil(validate.message({ type = "future_message", id = "1-1" }))
  end)
end)
