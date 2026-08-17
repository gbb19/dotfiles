local filter = require("plugins.snacks.dashboard_filter")
local assertions = 0

local function check(condition, message)
  assertions = assertions + 1
  if not condition then error(message, 2) end
end

local home = vim.fn.expand("~")
check(filter.allow(vim.fs.joinpath(home, "repo/app/src/main.lua")), "normal project files should remain visible")
check(filter.allow(vim.fs.joinpath(home, "repo/app/.env.example")), "example environments should remain visible")
check(filter.allow(vim.fs.joinpath(home, ".ssh-notes/README.md")), "similarly named directories should not match")

for _, path in ipairs({
  vim.fs.joinpath(home, ".ssh/config"),
  vim.fs.joinpath(home, ".gnupg/gpg.conf"),
  vim.fs.joinpath(home, ".aws/credentials"),
  vim.fs.joinpath(home, ".config/gh/hosts.yml"),
  vim.fs.joinpath(home, "repo/app/.git/COMMIT_EDITMSG"),
  vim.fs.joinpath(home, "repo/app/.git/COMIT_EDITMSG"),
  vim.fs.joinpath(home, "repo/app/node_modules/pkg/index.js"),
  vim.fs.joinpath(home, "repo/app/.venv/pyvenv.cfg"),
  vim.fs.joinpath(home, "repo/app/.env.local"),
  vim.fs.joinpath(home, "repo/app/server.key"),
}) do
  check(filter.excluded(path), ("sensitive or generated path should be excluded: %s"):format(path))
end

print(("Dashboard filter tests passed: %d assertions"):format(assertions))
