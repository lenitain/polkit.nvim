vim.opt.runtimepath:prepend(vim.fn.getcwd())

local harness = require("tests.harness")

describe = harness.describe
it = harness.it
before_each = harness.before_each
after_each = harness.after_each

require("tests.spec.config_spec")
require("tests.spec.validate_spec")
require("tests.spec.protocol_spec")
require("tests.spec.input_spec")
require("tests.spec.input_read_spec")
require("tests.spec.render_spec")
require("tests.spec.session_spec")
require("tests.spec.client_spec")

if harness.run() then
  vim.cmd("qa!")
else
  vim.cmd("cquit 1")
end
