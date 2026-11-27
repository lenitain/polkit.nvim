vim.api.nvim_create_user_command("PolkitUI", function()
  require("polkit.ui.client").run({ exit = false })
end, { desc = "Connect to polkit-agentd and show the authentication UI" })
