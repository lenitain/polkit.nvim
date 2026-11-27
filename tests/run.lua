vim.opt.runtimepath:prepend(vim.fn.getcwd())

local protocol = require("polkit.protocol")
local render = require("polkit.ui.render")

local function check(condition, message)
  if not condition then
    error(message, 2)
  end
end

do
  local message = { type = "hello", version = 1, pid = 42 }
  local decoded = protocol.decode(protocol.encode(message))
  check(decoded.type == "hello", "hello type round-trip")
  check(decoded.version == 1, "hello version round-trip")
  check(decoded.pid == 42, "hello pid round-trip")
end

do
  local secret = "\0\1\255hello\n"
  check(protocol.decode_secret(protocol.encode_secret(secret)) == secret, "base64 round-trip")
  check(protocol.encode_secret("") == "", "empty secret encodes to an empty string")
end

do
  local renderer = render.new()
  renderer:set_request({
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
  })
  local lines = vim.api.nvim_buf_get_lines(renderer.buf, 0, -1, false)
  local text = table.concat(lines, "\n")
  check(text:find("Authentication Required", 1, true) ~= nil, "title rendered")
  check(text:find("Authentication is required", 1, true) ~= nil, "message rendered")
  check(text:find("Action: org.freedesktop.policykit.exec", 1, true) ~= nil, "action rendered")
  check(text:find("pkexec true (pid 1234)", 1, true) ~= nil, "caller rendered")
  check(text:find("Attempt 1/3", 1, true) ~= nil, "attempt rendered")
  renderer:set_done("success")
  lines = vim.api.nvim_buf_get_lines(renderer.buf, 0, -1, false)
  check(table.concat(lines, "\n"):find("Authenticated", 1, true) ~= nil, "success rendered")
end

do
  local renderer = render.new()
  renderer:set_request({
    type = "auth_request",
    id = "1-2",
    action = { id = "org.example.test", message = "Test", icon_name = "" },
    details = vim.NIL,
    caller = vim.NIL,
    subject = vim.NIL,
    identities = {},
    attempt = 1,
    max_attempts = 3,
    pending = 0,
  })
  local text = table.concat(vim.api.nvim_buf_get_lines(renderer.buf, 0, -1, false), "\n")
  check(text:find("Test", 1, true) ~= nil, "null process fields render")
end

do
  local previous = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_win_set_buf(0, previous)
  local renderer = render.new()
  check(vim.api.nvim_get_current_buf() ~= previous, "renderer switches windows")
  renderer:close()
  check(vim.api.nvim_get_current_buf() == previous, "renderer restores the previous buffer")
end

print("polkit.nvim tests: ok")
vim.cmd("qa!")
