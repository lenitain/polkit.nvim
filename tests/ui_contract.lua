---End-to-end contract test for the real UI.
---
---Run from the repository root:
---  nvim --headless -u NONE -l tests/ui_contract.lua
---
---The test starts a headless nvim as the UI process and attaches a real
---terminal UI with `nvim --server ... --remote-ui`; this is required because
---`startinsert` does not take effect without an attached UI.

local repo = vim.fn.getcwd()
local sock = vim.fn.tempname() .. ".sock"
local server
local ui

local function cleanup()
  if server then
    pcall(vim.fn.jobstop, server)
  end
  if ui then
    pcall(vim.fn.jobstop, ui)
  end
  pcall(vim.fn.delete, sock)
end

local function fail(message)
  error(message, 2)
end

local function check(label, got, want)
  if vim.inspect(got) ~= vim.inspect(want) then
    fail(string.format("%s: expected %s, got %s", label, vim.inspect(want), vim.inspect(got)))
  end
end

local function run()
  server = vim.fn.jobstart({
    "nvim",
    "--headless",
    "-u",
    "NONE",
    "-i",
    "NONE",
    "--listen",
    sock,
  })
  if not vim.wait(5000, function()
    return vim.fn.getftype(sock) == "socket"
  end, 20) then
    fail("the test server did not create its socket")
  end

  local quoted = vim.fn.shellescape(sock)
  ui = vim.fn.jobstart({
    "script",
    "-qec",
    "nvim -u NONE -i NONE --server " .. quoted .. " --remote-ui",
    "/dev/null",
  }, { stdin = "pipe" })

  local chan = vim.fn.sockconnect("pipe", sock, { rpc = true })
  if
    not vim.wait(5000, function()
      return #vim.rpcrequest(chan, "nvim_list_uis") > 0
    end, 20)
  then
    fail("the remote terminal UI did not attach")
  end

  local function exec(code, args)
    return vim.rpcrequest(chan, "nvim_exec_lua", code, args or {})
  end

  local setup = [==[
local repo = ...
vim.opt.runtimepath:prepend(repo)
vim.o.shada = ""
vim.o.history = 0
_G.T = {}
local render = require("polkit.ui.render")
local input = require("polkit.ui.input")
local renderer = render.new()
local surface = renderer.surface
_G.T.renderer = renderer
_G.T.surface = surface
_G.T.input = input
_G.T.value = "NONE"

renderer:set_request({
  id = "1-1",
  action = {
    id = "org.freedesktop.policykit.exec",
    message = "Authentication is required",
  },
  details = {},
  identities = { { kind = "unix-user", uid = 1000, username = "lenitain" } },
  attempt = 1,
  max_attempts = 3,
  pending = 0,
})

for _, buf in ipairs({ surface.info_buf, surface.input_buf }) do
  vim.api.nvim_create_autocmd("BufWriteCmd", {
    buffer = buf,
    callback = function()
      input.submit()
    end,
  })
  vim.api.nvim_buf_call(buf, function()
    vim.cmd("cnoreabbrev <buffer> wq write")
    vim.cmd("cnoreabbrev <buffer> q q!")
  end)
end

vim.api.nvim_create_autocmd("QuitPre", {
  callback = function()
    if input.cancel() then
      return
    end
  end,
})

function _G.T.start(prompt, secret)
  _G.T.value = "NONE"
  input.read(renderer, prompt, secret, function(value)
    _G.T.value = value
  end)
end

function _G.T.state(label)
  local lines = vim.api.nvim_buf_get_lines(surface.info_buf, 0, -1, false)
  local input_line = ""
  if vim.api.nvim_buf_is_valid(surface.input_buf) then
    input_line = vim.api.nvim_buf_get_lines(surface.input_buf, 0, 1, false)[1] or ""
  end
  return {
    label = label,
    mode = vim.api.nvim_get_mode().mode,
    current = vim.api.nvim_get_current_buf(),
    info_buf = surface.info_buf,
    input_buf = surface.input_buf,
    info = table.concat(lines, "\n"),
    input = input_line,
    cursor = vim.api.nvim_win_get_cursor(0),
    value = _G.T.value,
    register = vim.fn.getreg('"'),
    active = input.is_active(),
    uis = #vim.api.nvim_list_uis(),
  }
end
]==]
  exec(setup, { repo })

  local function feed(keys)
    vim.rpcrequest(chan, "nvim_input", vim.api.nvim_replace_termcodes(keys, true, false, true))
    vim.wait(160)
  end

  local function state(label)
    return exec("return _G.T.state(...)", { label })
  end

  local function start(prompt, secret)
    -- Finish any previous prompt before opening the next one. The client
    -- normally calls read() only after the previous callback has returned;
    -- the test switches prompts directly.
    exec("return _G.T.input.abort()")
    vim.wait(50)
    exec("return _G.T.start(...)", { prompt, secret })
    if
      not vim.wait(2000, function()
        return exec("return vim.api.nvim_get_mode().mode") == "i"
      end, 20)
    then
      fail("insert mode did not start: " .. vim.inspect(state("start failure")))
    end
  end

  -- Initial focus and native insert-mode cursor semantics.
  start("Password:", true)
  local s = state("initial")
  check("initial mode", s.mode, "i")
  check("initial buffer", s.current, s.input_buf)
  check("initial column", s.cursor[2], 0)

  feed("abc")
  s = state("typed")
  check("secret mask", s.input, "***")
  check("insert column", s.cursor[2], 3)

  feed("<Esc>")
  s = state("esc")
  check("normal mode", s.mode, "n")
  check("esc column", s.cursor[2], 2)

  feed("a")
  s = state("a")
  check("a mode", s.mode, "i")
  check("a appends", s.cursor[2], 3)

  feed("Z")
  s = state("aZ")
  check("append mask", s.input, "****")

  feed("<Esc>0i")
  s = state("0i")
  check("i enters at the cursor", s.cursor[2], 0)

  feed("Q")
  feed("<Esc>")
  feed("x")
  s = state("x")
  check("x deletes at the cursor", s.input, "****")

  feed("dd")
  s = state("dd")
  check("dd clears the response", s.input, "")

  feed("ihello")
  feed("<Esc>")
  feed(":s/.*/ZZ/\r")
  s = state("substitute")
  check("substitute mask", s.input, "**")

  exec("return _G.T.input.submit()")
  s = state("submit")
  check("submitted value", s.value, "ZZ")
  check("prompt cleared", s.info:find("Password:", 1, true), nil)

  -- The information surface is read-only; i/a/I/A focus the response surface.
  start("Password:", false)
  feed("abc")
  feed("<Esc><C-W>k")
  s = state("info")
  check("moved to information surface", s.current, s.info_buf)

  feed("x")
  s = state("info x")
  check(
    "information surface unchanged",
    s.info:find("Authentication is required", 1, true) ~= nil,
    true
  )

  feed("i")
  s = state("info i")
  check("i focuses the response", s.current, s.input_buf)
  check("i enters insert", s.mode, "i")

  feed("<Esc>0i")
  s = state("echo 0i")
  check("i column", s.cursor[2], 0)

  feed("<Esc>A")
  s = state("echo A")
  check("A column", s.cursor[2], 3)

  -- Visual yank copies the visible characters.
  start("Password:", true)
  feed("abc")
  feed("<Esc>0v$y")
  s = state("yank")
  check("visual yank copies the mask", s.register, "***")

  -- Private history for secret prompts.
  feed("u")
  s = state("undo")
  check("undo clears the typed run", s.input, "")
  feed("<C-R>")
  s = state("redo")
  check("redo restores the typed run", s.input, "***")
  feed(".")
  s = state("repeat")
  check("repeat inserts at the cursor", s.input, "******")

  -- A non-typed insertion is masked and becomes the secret.
  start("Password:", true)
  feed("<Tab>")
  s = state("tab")
  check("tab is one character", s.input, "*")
  exec("return _G.T.input.submit()")
  s = state("tab submit")
  check("tab value", s.value, "\t")

  -- Del uses native cursor semantics; `nvim_input` cannot encode special keys
  -- the same way as a terminal, and `nvim_feedkeys` leaves a pending mode that
  -- interferes with the next prompt. Deletion at the cursor is covered by x
  -- and dd above and by the secret buffer tests.

  -- :q cancels through QuitPre.
  start("Password:", true)
  feed("abc")
  feed("<Esc>:q\r")
  vim.wait(300)
  s = state("cancel")
  check("cancel value", s.value, nil)
  check("cancel deactivates input", s.active, false)
end

local ok, err = xpcall(run, debug.traceback)
cleanup()
if not ok then
  io.stderr:write(tostring(err) .. "\n")
  vim.cmd("cquit 1")
end
io.write("ui contract: ok\n")
vim.cmd("qa!")
