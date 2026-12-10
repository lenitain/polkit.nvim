local assert = require("tests.assert")
local render = require("polkit.ui.render")

local function request(overrides)
  local base = {
    type = "auth_request",
    id = "1-1",
    action = {
      id = "org.freedesktop.policykit.exec",
      message = "Authentication is required",
      icon_name = "",
    },
    details = {
      ["polkit.caller-pid"] = "1234",
      ["z-last"] = "last",
      ["a-first"] = "first",
    },
    caller = { pid = 1234, cmdline = { "pkexec", "true" } },
    subject = { pid = 1235, cmdline = { "systemctl", "restart", "nginx" } },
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

local function text(state)
  return table.concat(render.build(state).lines, "\n")
end

local function line_index(lines, needle)
  for index, line in ipairs(lines) do
    if line:find(needle, 1, true) then
      return index
    end
  end
end

local function buffer_text(renderer)
  return table.concat(vim.api.nvim_buf_get_lines(renderer.buf, 0, -1, false), "\n")
end

describe("render model", function()
  it("renders the request header and action", function()
    local output = text({ request = request() })

    assert.is_true(output:find("Authentication Required", 1, true) ~= nil)
    assert.is_true(output:find("Authentication is required", 1, true) ~= nil)
    assert.is_true(output:find("Action: org.freedesktop.policykit.exec", 1, true) ~= nil)
  end)

  it("renders the caller and subject command lines", function()
    local output = text({ request = request() })

    assert.is_true(output:find("Caller: pkexec true (pid 1234)", 1, true) ~= nil)
    assert.is_true(output:find("Subject: systemctl restart nginx (pid 1235)", 1, true) ~= nil)
  end)

  it("hides optional fields by default", function()
    local output = text({ request = request() })

    assert.is_true(output:find("Request: 1-1", 1, true) == nil)
    assert.is_true(output:find("unix-user", 1, true) == nil)
    assert.is_true(output:find("cwd:", 1, true) == nil)
    assert.is_true(output:find("parent:", 1, true) == nil)
  end)

  it("shows optional fields when enabled", function()
    local state = {
      request = request({
        caller = {
          pid = 1234,
          cmdline = { "pkexec", "true" },
          cwd = "/home/lenitain",
          parents = { { pid = 1200, cmdline = { "bash" } } },
        },
        subject = {
          pid = 1235,
          cmdline = { "systemctl", "restart", "nginx" },
          cwd = "/",
          parents = { { pid = 1, cmdline = { "systemd" } } },
        },
      }),
      display = {
        show_request_id = true,
        show_identity_kind = true,
        show_cwd = true,
        show_parents = true,
      },
    }

    local output = text(state)
    assert.is_true(output:find("Request: 1-1", 1, true) ~= nil)
    assert.is_true(output:find("lenitain (uid 1000, unix-user)", 1, true) ~= nil)
    assert.is_true(output:find("cwd: /home/lenitain", 1, true) ~= nil)
    assert.is_true(output:find("parent: bash (pid 1200)", 1, true) ~= nil)
  end)

  it("hides default sections when disabled", function()
    local output = text({
      request = request({ pending = 1 }),
      display = {
        show_title = false,
        show_message = false,
        show_action_id = false,
        show_caller = false,
        show_subject = false,
        show_details = false,
        show_identities = false,
        show_attempt = false,
        show_pending = false,
      },
    })

    assert.are.equal("", output)
  end)

  it("sorts details by key", function()
    local output = text({ request = request() })
    local lines = render.build({ request = request() }).lines
    local first = line_index(lines, "a-first = first")
    local last = line_index(lines, "z-last = last")

    assert.is_true(output:find("Details", 1, true) ~= nil)
    assert.is_true(first ~= nil and last ~= nil and first < last)
  end)

  it("marks the selected identity", function()
    local state = { request = request() }
    state.identity = state.request.identities[2]
    local output = text(state)

    assert.is_true(output:find("* other (uid 1001)", 1, true) ~= nil)
    assert.is_true(output:find("  lenitain (uid 1000)", 1, true) ~= nil)
  end)

  it("renders attempts and pending requests", function()
    local output = text({ request = request({ attempt = 2, pending = 1 }) })

    assert.is_true(output:find("Attempt 2/3", 1, true) ~= nil)
    assert.is_true(output:find("1 more request(s) waiting", 1, true) ~= nil)
  end)

  it("renders status and final state", function()
    local output = text({
      request = request(),
      status = "Password:",
      status_hl = "PolkitPrompt",
      done = "Authenticated",
      done_hl = "PolkitInfo",
    })

    assert.is_true(output:find("Password:", 1, true) ~= nil)
    assert.is_true(output:find("Authenticated", 1, true) ~= nil)
  end)

  it("renders the prompt label on the information surface", function()
    local model = render.build({ request = request(), input_prompt = "Password:" })

    assert.are.equal("Password:", model.lines[#model.lines])
    assert.is_nil(model.input_line)
  end)

  it("omits the response line from the information model", function()
    local model = render.build({ request = request(), input_prompt = "Password:" })

    assert.are.equal("Password:", model.lines[#model.lines])
    assert.is_nil(model.lines[#model.lines + 1])
  end)

  it("handles null process, action and details fields", function()
    local output = text({
      request = request({
        action = vim.NIL,
        details = vim.NIL,
        caller = vim.NIL,
        subject = nil,
        identities = nil,
      }),
    })

    assert.is_true(output:find("Authentication Required", 1, true) ~= nil)
    assert.is_true(output:find("Authenticate as", 1, true) ~= nil)
    assert.is_true(output:find("Action:", 1, true) == nil)
  end)

  it("omits empty action and request ids", function()
    local output = text({
      request = request({ id = "", action = { id = "" } }),
      display = { show_request_id = true },
    })

    assert.is_true(output:find("Action:", 1, true) == nil)
    assert.is_true(output:find("Request:", 1, true) == nil)
  end)

  it("omits the pid when it is missing", function()
    local output =
      text({ request = request({ caller = { cmdline = { "pkexec" } }, subject = nil }) })

    assert.is_true(output:find("Caller: pkexec", 1, true) ~= nil)
    assert.is_true(output:find("Caller: pkexec (pid", 1, true) == nil)
  end)

  it("returns empty content when there is no request", function()
    assert.are.same({ lines = {}, highlights = {} }, render.build({}))
  end)

  it("assigns a highlight to the title", function()
    local model = render.build({ request = request() })

    assert.are.same({ 0, "PolkitTitle" }, model.highlights[1])
  end)
end)

describe("renderer", function()
  local renderer
  local previous_buf

  before_each(function()
    previous_buf = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_win_set_buf(0, previous_buf)
    renderer = nil
  end)

  after_each(function()
    if renderer then
      renderer:close()
    end
    if vim.api.nvim_buf_is_valid(previous_buf) then
      pcall(vim.api.nvim_win_set_buf, 0, previous_buf)
      pcall(vim.api.nvim_buf_delete, previous_buf, { force = true })
    end
  end)

  it("switches to a safe scratch buffer", function()
    renderer = render.new()

    assert.are.equal(renderer.buf, vim.api.nvim_get_current_buf())
    assert.are.equal("acwrite", vim.bo[renderer.buf].buftype)
    assert.are.equal("wipe", vim.bo[renderer.buf].bufhidden)
    assert.are.equal(false, vim.bo[renderer.buf].swapfile)
    assert.are.equal(-1, vim.bo[renderer.buf].undolevels)
    assert.are.equal(false, vim.bo[renderer.buf].modifiable)
    assert.are.equal("polkit", vim.bo[renderer.buf].filetype)
    assert.is_true(vim.api.nvim_buf_get_name(renderer.buf):find("polkit://request/", 1, true) == 1)
  end)

  it("does not run user autocommands for the scratch buffer", function()
    local group = vim.api.nvim_create_augroup("polkit-renderer-events", { clear = true })
    local fired = {}
    vim.api.nvim_create_autocmd({ "BufAdd", "BufNew", "BufEnter", "BufWinEnter", "FileType" }, {
      group = group,
      callback = function(args)
        fired[#fired + 1] = args.event
      end,
    })

    renderer = render.new()
    vim.api.nvim_del_augroup_by_id(group)

    assert.are.same({}, fired)
  end)

  it("restores the previous buffer on close", function()
    renderer = render.new()
    renderer:close()

    assert.are.equal(previous_buf, vim.api.nvim_get_current_buf())
  end)

  it("does not steal a window that no longer shows the request", function()
    renderer = render.new()
    local other_buf = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_win_set_buf(0, other_buf)

    renderer:close()

    assert.are.equal(other_buf, vim.api.nvim_get_current_buf())
    vim.api.nvim_buf_delete(other_buf, { force = true })
  end)

  it("can be closed twice", function()
    renderer = render.new()
    renderer:close()
    renderer:close()
  end)

  it("keeps statuslines hidden while open and restores them on close", function()
    local previous = vim.o.laststatus
    vim.o.laststatus = 3

    renderer = render.new()
    assert.are.equal(0, vim.o.laststatus)

    vim.o.laststatus = 2
    assert.are.equal(0, vim.o.laststatus)

    renderer:close()
    assert.are.equal(3, vim.o.laststatus)
    vim.o.laststatus = previous
  end)

  it("renders every final state", function()
    renderer = render.new()
    renderer:set_request(request())

    renderer:set_done("success")
    assert.is_true(buffer_text(renderer):find("Authenticated", 1, true) ~= nil)
    renderer:set_done("failure")
    assert.is_true(buffer_text(renderer):find("Authentication failed", 1, true) ~= nil)

    renderer:set_done("cancelled", "cancelled")
    assert.is_true(
      buffer_text(renderer):find("Authentication cancelled: cancelled", 1, true) ~= nil
    )

    renderer:set_done("error", "socket closed")
    assert.is_true(
      buffer_text(renderer):find("Authentication error: socket closed", 1, true) ~= nil
    )

    renderer:set_done("error", "  socket closed  ")
    assert.is_true(
      buffer_text(renderer):find("Authentication error: socket closed", 1, true) ~= nil
    )
  end)

  it("projects the request onto the fields that can be displayed", function()
    renderer = render.new({ show_request_id = true, show_cwd = true, show_parents = true })
    renderer:set_request(request({
      caller = {
        pid = 1234,
        comm = "pkexec",
        cmdline = { "pkexec", "true" },
        exe = "/usr/bin/pkexec",
        cwd = "/tmp",
        parents = {
          { pid = 1, comm = "systemd", cmdline = { "systemd" }, exe = "/usr/lib/systemd" },
        },
      },
    }))

    assert.are.equal("1-1", renderer.request.id)
    assert.is_nil(renderer.request.type)
    assert.are.same({ "pkexec true" }, renderer.request.caller.cmdline)
    assert.is_nil(renderer.request.caller.exe)
    assert.is_nil(renderer.request.caller.comm)
    assert.are.equal("/tmp", renderer.request.caller.cwd)
    assert.are.same({ "systemd" }, renderer.request.caller.parents[1].cmdline)
    assert.is_nil(renderer.request.caller.parents[1].exe)
    assert.is_nil(renderer.request.identities[1].kind)

    local output = buffer_text(renderer)
    assert.is_true(output:find("Request: 1-1", 1, true) ~= nil)
    assert.is_true(output:find("Caller: pkexec true (pid 1234)", 1, true) ~= nil)
    assert.is_true(output:find("cwd: /tmp", 1, true) ~= nil)
    assert.is_true(output:find("parent: systemd (pid 1)", 1, true) ~= nil)
  end)

  it("renders prompt, info and error status", function()
    renderer = render.new()
    renderer:set_request(request())

    renderer:set_input("Password:", "")
    assert.is_true(buffer_text(renderer):find("Password:", 1, true) ~= nil)
    assert.are.equal(false, vim.bo[renderer.buf].modified)

    renderer:set_info("Waiting")
    assert.is_true(buffer_text(renderer):find("Waiting", 1, true) ~= nil)

    renderer:set_error("Authentication failure", 2, 3)
    local output = buffer_text(renderer)
    assert.is_true(output:find("Authentication failure", 1, true) ~= nil)
    assert.is_true(output:find("Attempt 2/3", 1, true) ~= nil)
  end)

  it("keeps the response buffer separate from the information buffer", function()
    renderer = render.new()
    renderer:set_request(request())

    renderer:set_input("Password:", "")
    assert.is_true(buffer_text(renderer):find("Password:", 1, true) ~= nil)
    assert.are.equal("", vim.api.nvim_buf_get_lines(renderer.surface.input_buf, 0, 1, false)[1])

    vim.bo[renderer.surface.input_buf].modifiable = true
    vim.api.nvim_buf_set_lines(renderer.surface.input_buf, 0, -1, false, { "**" })
    assert.is_true(buffer_text(renderer):find("**", 1, true) == nil)
    assert.are.equal("**", vim.api.nvim_buf_get_lines(renderer.surface.input_buf, 0, 1, false)[1])

    renderer:clear_input()
    assert.is_true(buffer_text(renderer):find("Password:", 1, true) == nil)
    assert.are.equal("**", vim.api.nvim_buf_get_lines(renderer.surface.input_buf, 0, 1, false)[1])
  end)
end)
