if vim.g.loaded_polkit_nvim then
  return
end
vim.g.loaded_polkit_nvim = true

vim.api.nvim_create_user_command("PolkitUI", function()
  require("polkit").run({ exit = false })
end, { desc = "Connect to polkit-agentd and show the authentication UI" })
