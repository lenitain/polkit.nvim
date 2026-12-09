local M = {}

---Configure the UI. Optional; the defaults keep the compact display.
---@param opts table?
---@return polkit.Config
function M.setup(opts)
  return require("polkit.config").setup(opts)
end

---Connect to polkit-agentd and show one authentication request.
---@param opts polkit.RunOpts?
---@return boolean
function M.run(opts)
  return require("polkit.ui.client").run(opts)
end

return M
