vim.opt.runtimepath:prepend(vim.fn.getcwd())
vim.o.shada = ""
vim.o.history = 0

local harness = require("tests.harness")

describe = harness.describe
it = harness.it
before_each = harness.before_each
after_each = harness.after_each

require("tests.spec.config_spec")
require("tests.spec.validate_spec")
require("tests.spec.protocol_spec")
require("tests.spec.secret_spec")
require("tests.spec.input_read_spec")
require("tests.spec.render_spec")
require("tests.spec.session_spec")
require("tests.spec.client_spec")

-- A stray `:q`/`:wq` in a test must not let the process exit 0 before the
-- summary is printed.
local finished = false
vim.api.nvim_create_autocmd("VimLeavePre", {
  callback = function()
    if not finished then
      vim.cmd("cquit 1")
    end
  end,
})

if harness.run() then
  finished = true
  vim.cmd("qa!")
else
  finished = true
  vim.cmd("cquit 1")
end
