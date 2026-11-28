local M = {}

---Connect to polkit-agentd and show one authentication request.
---@param opts polkit.RunOpts?
---@return boolean
function M.run(opts)
  return require("polkit.ui.client").run(opts)
end

return M
