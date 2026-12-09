local M = {}

---@class polkit.Hooks
---@field on_request fun(request: table)
---@field on_prompt fun(prompt: table)
---@field on_done fun(result: string, message: string?)

---@class polkit.Config
---@field show_title boolean
---@field show_message boolean
---@field show_action_id boolean
---@field show_request_id boolean
---@field show_caller boolean
---@field show_subject boolean
---@field show_cwd boolean
---@field show_parents boolean
---@field show_details boolean
---@field show_identities boolean
---@field show_identity_kind boolean
---@field show_attempt boolean
---@field show_pending boolean
---@field use_prompt_attempt boolean
---@field hooks polkit.Hooks

local function noop() end

---@return polkit.Hooks
local function default_hooks()
  return {
    on_request = noop,
    on_prompt = noop,
    on_done = noop,
  }
end

---@class polkit.ConfigField
---@field type string
---@field default boolean

---@type table<string, polkit.ConfigField>
local schema = {
  show_title = { type = "boolean", default = true },
  show_message = { type = "boolean", default = true },
  show_action_id = { type = "boolean", default = true },
  show_request_id = { type = "boolean", default = false },
  show_caller = { type = "boolean", default = true },
  show_subject = { type = "boolean", default = true },
  show_cwd = { type = "boolean", default = false },
  show_parents = { type = "boolean", default = false },
  show_details = { type = "boolean", default = true },
  show_identities = { type = "boolean", default = true },
  show_identity_kind = { type = "boolean", default = false },
  show_attempt = { type = "boolean", default = true },
  show_pending = { type = "boolean", default = true },
  use_prompt_attempt = { type = "boolean", default = false },
}

---@return polkit.Config
function M.defaults()
  local config = {}
  for key, field in pairs(schema) do
    config[key] = field.default
  end
  config.hooks = default_hooks()
  return config
end

local current = M.defaults()

---Configure the UI. Each call starts from the defaults; unspecified keys keep
---their default value.
---@param opts table?
---@return polkit.Config
function M.setup(opts)
  opts = opts or {}
  if type(opts) ~= "table" then
    vim.notify("polkit: setup() expects a table", vim.log.levels.WARN)
    return current
  end

  local config = M.defaults()
  for key, value in pairs(opts) do
    if key == "hooks" then
      if type(value) ~= "table" then
        vim.notify("polkit: setup option 'hooks' must be a table", vim.log.levels.WARN)
      else
        for name, hook in pairs(value) do
          if config.hooks[name] == nil then
            vim.notify(
              string.format("polkit: unknown hook '%s'", tostring(name)),
              vim.log.levels.WARN
            )
          elseif type(hook) ~= "function" then
            vim.notify(
              string.format("polkit: hook '%s' must be a function", name),
              vim.log.levels.WARN
            )
          else
            config.hooks[name] = hook
          end
        end
      end
    else
      local field = schema[key]
      if not field then
        vim.notify(
          string.format("polkit: unknown setup option '%s'", tostring(key)),
          vim.log.levels.WARN
        )
      elseif type(value) ~= field.type then
        local expected = field.type == "boolean" and "true or false" or field.type
        vim.notify(
          string.format("polkit: setup option '%s' must be %s", key, expected),
          vim.log.levels.WARN
        )
      else
        config[key] = value
      end
    end
  end

  current = config
  return current
end

---@return polkit.Config
function M.get()
  return current
end

return M
