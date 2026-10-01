local env_mod = require("plugins.hurl.environment")

local failures = {}
local assertions = 0

local function check(condition, message)
  assertions = assertions + 1
  if not condition then failures[#failures + 1] = message end
end

-- Test 1: Project root resolution
local temp_dir = vim.fn.tempname()
vim.fn.mkdir(temp_dir, "p")
local test_file = vim.fs.joinpath(temp_dir, "test.hurl")
vim.fn.writefile({ "GET https://example.com" }, test_file)

local test_buf = vim.api.nvim_create_buf(false, false)
vim.api.nvim_buf_set_name(test_buf, test_file)

local root = env_mod.project_root(test_buf)
check(root ~= nil and root ~= "", "project_root should resolve for buffer")

-- Test 2: Discovery of environment files
local env_local = vim.fs.joinpath(temp_dir, ".env.local")
local env_prod = vim.fs.joinpath(temp_dir, ".env.production")
vim.fn.writefile({ "api_url=http://localhost:3000" }, env_local)
vim.fn.writefile({ "api_url=https://prod.example.com" }, env_prod)

local discovered = env_mod.discover_envs(temp_dir)
check(discovered["local"] ~= nil, "discover_envs should find .env.local")
check(discovered["production"] ~= nil, "discover_envs should find .env.production")

-- Test 3: Selection and persistence
env_mod.set(test_buf, "local")
check(env_mod.get(test_buf) == "local", "environment should persist for project root")

local flags = env_mod.flags(test_buf)
check(flags[1] == "--variables-file" and flags[2] == env_local, "flags should provide --variables-file")

-- Cleanup
pcall(vim.fn.delete, temp_dir, "rf")
pcall(vim.api.nvim_buf_delete, test_buf, { force = true })

if #failures > 0 then
  error(("Hurl environment test failed (%d/%d):\n- %s\n"):format(#failures, assertions, table.concat(failures, "\n- ")))
end

print(("Hurl environment test passed: %d assertions"):format(assertions))
