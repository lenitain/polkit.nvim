local M = {}

local namespace = vim.api.nvim_create_namespace("polkit")
local defined = false

local groups = {
  PolkitTitle = "Title",
  PolkitLabel = "Identifier",
  PolkitValue = "Normal",
  PolkitError = "ErrorMsg",
  PolkitInfo = "MoreMsg",
  PolkitMuted = "Comment",
  PolkitPrompt = "Question",
}

function M.define()
  if defined then
    return
  end
  defined = true

  for group, link in pairs(groups) do
    vim.api.nvim_set_hl(0, group, { link = link, default = true })
  end
end

---@return integer
function M.namespace()
  return namespace
end

return M
