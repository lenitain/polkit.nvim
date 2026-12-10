local assert = require("tests.assert")
local protocol = require("polkit.protocol")
local session = require("polkit.ui.session")

local function auth_request(overrides)
  local base = {
    type = "auth_request",
    id = "1-1",
    action = {
      id = "org.freedesktop.policykit.exec",
      message = "Authentication is required",
    },
    details = {},
    caller = nil,
    subject = nil,
    identities = {
      { kind = "unix-user", uid = 1000, username = "lenitain" },
      { kind = "unix-user", uid = 1001, username = "other" },
    },
    attempt = 1,
    max_attempts = 3,
    pending = 0,
  }
  return vim.tbl_extend("force", base, overrides or {})
end

local function fake_renderer()
  local renderer = {
    events = {},
    request = nil,
    identity = nil,
    status = nil,
    status_hl = nil,
    done = nil,
    done_hl = nil,
    done_message = nil,
  }

  function renderer:set_request(message)
    self.request = message
    self.identity = nil
    table.insert(self.events, "request")
  end

  function renderer:set_identity(identity)
    self.identity = identity
    table.insert(self.events, "identity")
  end

  function renderer:set_attempt(attempt, max_attempts)
    self.attempt = attempt
    self.max_attempts = max_attempts
    table.insert(self.events, "attempt")
  end

  function renderer:set_info(text)
    self.status = text
    self.status_hl = "PolkitInfo"
    table.insert(self.events, "info")
  end

  function renderer:set_error(text, attempt, max_attempts)
    self.status = text
    self.status_hl = "PolkitError"
    self.attempt = attempt
    self.max_attempts = max_attempts
    table.insert(self.events, "error")
  end

  function renderer:set_done(result, message)
    self.done = result
    self.done_message = message
    table.insert(self.events, "done")
  end

  function renderer:set_prompt(prompt)
    self.input_prompt = prompt
    table.insert(self.events, prompt and "prompt" or "prompt_clear")
  end

  function renderer:clear_input()
    self.input_prompt = nil
    table.insert(self.events, "clear_input")
  end

  function renderer:set_input(prompt, _)
    self.input_prompt = prompt
    table.insert(self.events, "input")
  end

  return renderer
end

local function harness(read_input, display)
  local state = {
    renderer = fake_renderer(),
    sent = {},
    cancelled = {},
    prompts = {},
    finished = false,
    session = nil,
  }

  state.session = session.new({
    render = state.renderer,
    display = display,
    send = function(message)
      table.insert(state.sent, message)
    end,
    read_input = function(renderer, prompt, secret, on_done)
      table.insert(state.prompts, { prompt = prompt, secret = secret })
      renderer:set_prompt(prompt)
      local value = read_input(prompt, secret)
      renderer:set_prompt(nil)
      on_done(value)
    end,
    cancel = function(id)
      table.insert(state.cancelled, id)
    end,
    finish = function()
      state.finished = true
    end,
  })

  return state
end

describe("session", function()
  it("selects the only identity without prompting", function()
    local state = harness(function()
      error("must not prompt for a single identity")
    end)

    state.session:handle(
      auth_request({ identities = { { kind = "unix-user", uid = 1000, username = "lenitain" } } })
    )

    assert.are.equal(0, #state.prompts)
    assert.are.same({
      type = "select_identity",
      id = "1-1",
      uid = 1000,
    }, state.sent[1])
    assert.are.equal(1000, state.renderer.identity.uid)
  end)

  it("prompts for an identity when several are offered", function()
    local state = harness(function()
      return "2"
    end)

    state.session:handle(auth_request())

    assert.are.equal(1, #state.prompts)
    assert.are.equal("Authenticate as [1]:", state.prompts[1].prompt)
    assert.are.equal(false, state.prompts[1].secret)
    assert.are.equal(1001, state.sent[1].uid)
  end)

  it("defaults to the first identity for empty or invalid input", function()
    for _, answer in ipairs({ "", "99", "nope" }) do
      local state = harness(function()
        return answer
      end)

      state.session:handle(auth_request())

      assert.are.equal(1000, state.sent[1].uid)
    end
  end)

  it("cancels when identity selection is cancelled", function()
    local state = harness(function()
      return nil
    end)

    state.session:handle(auth_request())

    assert.are.equal(0, #state.sent)
    assert.are.same({ "1-1" }, state.cancelled)
    assert.are.equal(false, state.finished)
  end)

  it("ends the request when no identities are offered", function()
    local state = harness(function()
      error("must not prompt without identities")
    end)

    state.session:handle(auth_request({ identities = {} }))

    assert.are.equal("error", state.renderer.done)
    assert.are.equal(true, state.finished)
    assert.are.equal(0, #state.sent)
  end)

  it("responds to a secret prompt with base64", function()
    local state = harness(function()
      return "hunter2"
    end)

    state.session:handle(auth_request({
      identities = { { kind = "unix-user", uid = 1000, username = "lenitain" } },
    }))
    state.session:handle({ type = "prompt", id = "1-1", text = "Password:", echo = false })

    assert.are.equal("Password:", state.prompts[1].prompt)
    assert.are.equal(true, state.prompts[1].secret)
    assert.are.equal("respond", state.sent[2].type)
    assert.are.equal("hunter2", protocol.decode_secret(state.sent[2].value))
    assert.are.equal("Waiting for authentication…", state.renderer.status)
  end)

  it("trims trailing whitespace from the prompt label", function()
    local cases = {
      { "Password:", "Password:" },
      { "Password:  ", "Password:" },
      { "", "" },
      { "  ", "" },
    }

    for _, case in ipairs(cases) do
      local state = harness(function()
        return ""
      end)

      state.session:handle({ type = "prompt", id = "1-1", text = case[1], echo = false })

      assert.are.equal(case[2], state.prompts[1].prompt)
    end
  end)

  it("passes echo through to non-secret prompts", function()
    local state = harness(function()
      return "lenitain"
    end)

    state.session:handle({ type = "prompt", id = "1-1", text = "Login:", echo = true })

    assert.are.equal(false, state.prompts[1].secret)
    assert.are.equal("lenitain", protocol.decode_secret(state.sent[1].value))
  end)

  it("cancels when a prompt is cancelled", function()
    local state = harness(function()
      return nil
    end)

    state.session:handle({ type = "prompt", id = "1-1", text = "Password:", echo = false })

    assert.are.same({ "1-1" }, state.cancelled)
    assert.are.equal(0, #state.sent)
  end)

  it("handles info and error messages", function()
    local state = harness(function()
      return ""
    end)

    state.session:handle({ type = "info", id = "1-1", text = "Press Enter" })
    assert.are.equal("Press Enter", state.renderer.status)
    assert.are.equal("PolkitInfo", state.renderer.status_hl)

    state.session:handle({
      type = "error",
      id = "1-1",
      text = "Failure",
      attempt = 2,
      max_attempts = 3,
    })
    assert.are.equal("Failure", state.renderer.status)
    assert.are.equal("PolkitError", state.renderer.status_hl)
    assert.are.equal(2, state.renderer.attempt)
    assert.are.equal(3, state.renderer.max_attempts)
  end)

  it("uses prompt attempts when configured", function()
    local state = harness(function()
      return ""
    end, { use_prompt_attempt = true })

    state.session:handle(auth_request())
    state.session:handle({
      type = "prompt",
      id = "1-1",
      text = "Password:",
      echo = false,
      attempt = 2,
      max_attempts = 3,
    })

    assert.are.equal(2, state.renderer.attempt)
    assert.are.equal(3, state.renderer.max_attempts)
  end)

  it("ignores prompt attempts by default", function()
    local state = harness(function()
      return ""
    end)

    state.session:handle(auth_request())
    state.session:handle({
      type = "prompt",
      id = "1-1",
      text = "Password:",
      echo = false,
      attempt = 2,
      max_attempts = 3,
    })

    assert.is_nil(state.renderer.attempt)
    assert.is_nil(state.renderer.max_attempts)
  end)

  it("closes on cancel_request", function()
    local state = harness(function()
      return ""
    end)

    state.session:handle({ type = "cancel_request", id = "1-1", reason = "superseded" })

    assert.are.equal("cancelled", state.renderer.done)
    assert.are.equal("superseded", state.renderer.done_message)
    assert.are.equal(true, state.finished)
  end)

  it("closes on done", function()
    local state = harness(function()
      return ""
    end)

    state.session:handle({ type = "done", id = "1-1", result = "success", message = nil })

    assert.are.equal("success", state.renderer.done)
    assert.are.equal(true, state.finished)
  end)

  it("ignores unknown message types", function()
    local state = harness(function()
      return ""
    end)

    state.session:handle({ type = "future_message", id = "1-1" })

    assert.are.equal(0, #state.renderer.events)
    assert.are.equal(0, #state.sent)
    assert.are.equal(false, state.finished)
  end)

  it("ends with an error on an invalid message", function()
    local state = harness(function()
      return ""
    end)

    state.session:handle({ type = "auth_request", id = "1-1", identities = "nope" })

    assert.are.equal("error", state.renderer.done)
    assert.is_true(state.renderer.done_message:find("invalid daemon message", 1, true) ~= nil)
    assert.are.equal(true, state.finished)
  end)

  it("calls hooks for request, prompt and done", function()
    local events = {}
    local state = harness(function()
      return "hunter2"
    end, {
      hooks = {
        on_request = function(request)
          table.insert(events, "request:" .. request.id)
        end,
        on_prompt = function(prompt)
          table.insert(events, "prompt:" .. prompt.text)
        end,
        on_done = function(result)
          table.insert(events, "done:" .. result)
        end,
      },
    })

    state.session:handle(auth_request({
      identities = { { kind = "unix-user", uid = 1000, username = "lenitain" } },
    }))
    state.session:handle({ type = "prompt", id = "1-1", text = "Password:", echo = false })
    state.session:handle({ type = "done", id = "1-1", result = "success", message = nil })

    assert.are.same({ "request:1-1", "prompt:Password:", "done:success" }, events)
  end)

  it("calls on_done when the user cancels", function()
    local events = {}
    local state = harness(function()
      return nil
    end, {
      hooks = {
        on_done = function(result)
          table.insert(events, result)
        end,
      },
    })

    state.session:handle(auth_request({
      identities = { { kind = "unix-user", uid = 1000, username = "lenitain" } },
    }))
    state.session:handle({ type = "prompt", id = "1-1", text = "Password:", echo = false })

    assert.are.same({ "cancelled" }, events)
  end)
end)
