local assert = require("tests.assert")
local config = require("polkit.config")

describe("config", function()
  local original_notify

  before_each(function()
    original_notify = vim.notify
    vim.notify = function() end
    config.setup()
  end)

  after_each(function()
    vim.notify = original_notify
    config.setup()
  end)

  it("keeps the default display", function()
    local loaded = config.get()

    assert.are.same(config.defaults(), loaded)
    assert.are.equal(true, loaded.show_title)
    assert.are.equal(true, loaded.show_message)
    assert.are.equal(true, loaded.show_details)
    assert.are.equal(true, loaded.show_attempt)
    assert.are.equal(false, loaded.show_identity_kind)
    assert.are.equal(false, loaded.show_request_id)
    assert.are.equal(false, loaded.show_cwd)
  end)

  it("applies known boolean switches", function()
    local loaded = config.setup({ show_cwd = true, show_parents = true, use_prompt_attempt = true })

    assert.are.equal(true, loaded.show_cwd)
    assert.are.equal(true, loaded.show_parents)
    assert.are.equal(true, loaded.use_prompt_attempt)
    assert.are.equal(false, loaded.show_request_id)
    assert.are.equal(false, loaded.show_identity_kind)
  end)

  it("applies hooks", function()
    local on_request = function() end
    local loaded = config.setup({ hooks = { on_request = on_request } })

    assert.are.equal(on_request, loaded.hooks.on_request)
    assert.are.equal("function", type(loaded.hooks.on_prompt))
    assert.are.equal("function", type(loaded.hooks.on_done))
  end)

  it("ignores unknown hooks and non-functions", function()
    local loaded = config.setup({
      hooks = {
        on_prompt = true,
        future_hook = function() end,
      },
    })

    assert.are.equal("function", type(loaded.hooks.on_prompt))
    assert.is_nil(loaded.hooks.future_hook)
  end)

  it("ignores unknown keys and non-boolean values", function()
    local loaded =
      config.setup({ show_cwd = "yes", show_identity_kind = true, future_option = true })

    assert.are.equal(false, loaded.show_cwd)
    assert.are.equal(true, loaded.show_identity_kind)
  end)

  it("resets unspecified keys on each setup call", function()
    config.setup({ show_cwd = true })
    local loaded = config.setup({ show_parents = true })

    assert.are.equal(false, loaded.show_cwd)
    assert.are.equal(true, loaded.show_parents)
  end)
end)
