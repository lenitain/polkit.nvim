local secret = require("polkit.ui.secret")

local M = {}

local INPUT_GROUP = "polkit_input"

---@class polkit.InputSession
---@field renderer polkit.Renderer
---@field surface polkit.Surface
---@field buf integer
---@field secret_prompt boolean
---@field secret polkit.Secret?
---@field on_done fun(value: string?)
---@field mappings table[]
---@field group integer
---@field finished boolean
---@field suppress boolean
---@field last_line string

---@type polkit.InputSession?
local active = nil

---@param session polkit.InputSession
---@param mode string
---@param lhs string
---@param rhs fun()
local function map(session, mode, lhs, rhs)
  local ok = pcall(vim.keymap.set, mode, lhs, rhs, {
    buffer = session.buf,
    nowait = true,
    silent = true,
  })
  if ok then
    session.mappings[#session.mappings + 1] = { mode, lhs }
  end
end

---@param session polkit.InputSession
---@param value string?
---@param notify boolean
local function cleanup(session, value, notify)
  if session.finished then
    return
  end
  session.finished = true
  if active == session then
    active = nil
  end

  if session.secret_prompt then
    local register = vim.fn.reg_recording()
    if register ~= "" then
      pcall(vim.cmd, "normal! q")
      pcall(vim.fn.setreg, register, "")
    end
  end

  pcall(vim.api.nvim_del_augroup_by_id, session.group)
  for _, mapping in ipairs(session.mappings) do
    pcall(vim.keymap.del, mapping[1], mapping[2], { buffer = session.buf })
  end
  session.mappings = {}

  if session.secret then
    session.secret:detach()
    session.secret = nil
  end

  session.surface:deactivate_input()
  session.renderer:set_prompt(nil)

  if notify then
    session.on_done(value)
  end
end

---Submit the prompt that is currently reading input.
---
---Returns false when no prompt is active.
---@return boolean
function M.submit()
  local session = active
  if not session then
    return false
  end
  local value = session.secret and session.secret:value() or session.surface:input_text()
  cleanup(session, value, true)
  return true
end

---Cancel the prompt that is currently reading input.
---
---Returns false when no prompt is active, so the caller can fall back to
---cancelling the request while the daemon waits for PAM.
---@return boolean
function M.cancel()
  local session = active
  if not session then
    return false
  end
  cleanup(session, nil, true)
  return true
end

---Drop the active reader without invoking its callback.
function M.abort()
  local session = active
  if session then
    cleanup(session, nil, false)
  end
end

---Start reading one line on the response buffer.
---
---The information surface shows the prompt label; the response buffer is a
---normal editable one-line buffer. Secret prompts display `*` while the real
---characters stay in Lua.
---@param renderer polkit.Renderer
---@param prompt string
---@param secret_prompt boolean
---@param on_done fun(value: string?)
function M.read(renderer, prompt, secret_prompt, on_done)
  if active then
    M.abort()
  end

  local surface = renderer.surface
  renderer:set_prompt(prompt)
  surface:activate_input(secret_prompt)

  local session = {
    renderer = renderer,
    surface = surface,
    buf = surface.input_buf,
    secret_prompt = secret_prompt,
    secret = nil,
    on_done = on_done,
    mappings = {},
    group = vim.api.nvim_create_augroup(INPUT_GROUP, { clear = true }),
    finished = false,
    suppress = false,
    last_line = surface:input_text(),
  }
  active = session

  -- The response is one line. Newline-producing keys are swallowed; linewise
  -- edits are caught by the buffer change guard below.
  map(session, "i", "<CR>", function() end)
  map(session, "i", "<NL>", function() end)
  map(session, "n", "o", function() end)
  map(session, "n", "O", function() end)

  if secret_prompt then
    -- Macro recording captures the typed keys, which would put the real
    -- password into a register. Stop a recording that was already active and
    -- stop any recording started while this prompt is active. Replaying an
    -- existing macro stays native.
    if vim.fn.reg_recording() ~= "" then
      pcall(vim.cmd, "normal! q")
    end
    vim.api.nvim_create_autocmd("RecordingEnter", {
      group = session.group,
      callback = function()
        local register = vim.fn.reg_recording()
        pcall(vim.cmd, "normal! q")
        if register ~= "" then
          pcall(vim.fn.setreg, register, "")
        end
      end,
    })

    session.secret = secret.new(surface)
    map(session, "n", "u", function()
      session.secret:undo()
    end)
    map(session, "n", "<C-R>", function()
      session.secret:redo()
    end)
    map(session, "n", ".", function()
      session.secret:repeat_last()
    end)
  else
    for _, event in ipairs({ "TextChanged", "TextChangedI", "TextChangedP" }) do
      vim.api.nvim_create_autocmd(event, {
        group = session.group,
        buffer = session.buf,
        callback = function()
          if session.finished or session.suppress then
            return
          end
          local lines = vim.api.nvim_buf_get_lines(session.buf, 0, -1, false)
          if #lines == 1 then
            session.last_line = lines[1] or ""
            return
          end
          session.suppress = true
          vim.bo[session.buf].modifiable = true
          vim.api.nvim_buf_set_lines(session.buf, 0, -1, false, { session.last_line })
          session.suppress = false
        end,
      })
    end
  end
end

---@return boolean
function M.is_active()
  return active ~= nil
end

return M
