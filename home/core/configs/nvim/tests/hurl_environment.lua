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
vim.fn.mkdir(vim.fs.joinpath(temp_dir, ".git"), "p")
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

-- Test 4: Parent-walking upward discovery
local sub_dir = vim.fs.joinpath(temp_dir, "services", "auth", "tests")
vim.fn.mkdir(sub_dir, "p")
local sub_file = vim.fs.joinpath(sub_dir, "login.hurl")
vim.fn.writefile({ "POST https://example.com/login" }, sub_file)

local auth_dir = vim.fs.joinpath(temp_dir, "services", "auth")
local auth_env = vim.fs.joinpath(auth_dir, ".env.service")
vim.fn.writefile({ "service_port=8080" }, auth_env)

local auth_local = vim.fs.joinpath(auth_dir, ".env.local")
vim.fn.writefile({ "api_url=http://localhost:8080" }, auth_local)

local sub_buf = vim.api.nvim_create_buf(false, false)
vim.api.nvim_buf_set_name(sub_buf, sub_file)

local sub_discovered = env_mod.discover_envs(temp_dir, sub_buf)
check(sub_discovered["service"] ~= nil, "should discover .env.service in parent directory")
check(sub_discovered["production"] ~= nil, "should discover .env.production from root parent")
check(sub_discovered["local"] == vim.fs.normalize(auth_local), "closest .env.local should take precedence over root")
check(sub_discovered["root:local"] ~= nil, "root .env.local should be available as root:local")

-- Test 5: Variable Cascading Inheritance
local root_base_env = vim.fs.joinpath(temp_dir, ".env")
vim.fn.writefile({ "global_api=https://api.example.com", "shared_secret=root123" }, root_base_env)

local auth_base_env = vim.fs.joinpath(auth_dir, ".env")
vim.fn.writefile({ "shared_secret=auth_override", "auth_db=postgres://localhost" }, auth_base_env)

-- Test 5a: Cascading inheritance when flavor exists only in child directory
env_mod.set(sub_buf, "service")
local chain_service = env_mod.chain(sub_buf)
check(#chain_service == 3, "chain should contain root .env, auth .env, and auth .env.service")
check(chain_service[1] == vim.fs.normalize(root_base_env), "first in chain should be root base .env")
check(chain_service[2] == vim.fs.normalize(auth_base_env), "second in chain should be auth base .env")
check(chain_service[3] == vim.fs.normalize(auth_env), "third in chain should be selected auth .env.service")

local service_flags = env_mod.flags(sub_buf)
check(#service_flags == 6, "service flags should contain 3 --variables-file pairs")
check(service_flags[1] == "--variables-file" and service_flags[2] == vim.fs.normalize(root_base_env), "first flag is root base")
check(service_flags[3] == "--variables-file" and service_flags[4] == vim.fs.normalize(auth_base_env), "second flag is auth base")
check(service_flags[5] == "--variables-file" and service_flags[6] == vim.fs.normalize(auth_env), "third flag is auth service")

-- Test 5b: Cascading inheritance when flavor exists in both parent and child directories
env_mod.set(sub_buf, "local")
local chain = env_mod.chain(sub_buf)
check(#chain == 4, "chain should contain root base, auth base, root local, and auth local")
check(chain[1] == vim.fs.normalize(root_base_env), "first in chain should be root base .env")
check(chain[2] == vim.fs.normalize(auth_base_env), "second in chain should be auth base .env")
check(chain[3] == vim.fs.normalize(env_local), "third in chain should be root .env.local")
check(chain[4] == vim.fs.normalize(auth_local), "fourth in chain should be auth .env.local")

local cascade_flags = env_mod.flags(sub_buf)
check(#cascade_flags == 8, "flags should contain 4 --variables-file pairs")
check(cascade_flags[1] == "--variables-file" and cascade_flags[2] == vim.fs.normalize(root_base_env), "first flag is root base")
check(cascade_flags[3] == "--variables-file" and cascade_flags[4] == vim.fs.normalize(auth_base_env), "second flag is auth base")
check(cascade_flags[5] == "--variables-file" and cascade_flags[6] == vim.fs.normalize(env_local), "third flag is root local")
check(cascade_flags[7] == "--variables-file" and cascade_flags[8] == vim.fs.normalize(auth_local), "fourth flag is auth local")

-- Test 6: Opt-out of inheritance
vim.g.HurlInheritParentEnv = false
local standalone_flags = env_mod.flags(sub_buf)
check(#standalone_flags == 2, "disabled inheritance should produce only 1 flag pair")
check(standalone_flags[2] == vim.fs.normalize(auth_local), "disabled inheritance should use only selected file")
vim.g.HurlInheritParentEnv = nil

-- Test 7: Non-git workspace upward environment discovery
local nongit_dir = vim.fn.tempname()
local nongit_api = vim.fs.joinpath(nongit_dir, "api")
vim.fn.mkdir(nongit_api, "p")
local nongit_hurl = vim.fs.joinpath(nongit_api, "http.hurl")
vim.fn.writefile({ "GET {{base_url}}" }, nongit_hurl)
local nongit_env = vim.fs.joinpath(nongit_dir, ".env.test")
vim.fn.writefile({ "base_url=https://httpbin.org/get" }, nongit_env)

local nongit_buf = vim.api.nvim_create_buf(false, false)
vim.api.nvim_buf_set_name(nongit_buf, nongit_hurl)

local nongit_root = env_mod.project_root(nongit_buf)
check(nongit_root == vim.fs.normalize(nongit_dir), "project_root should find highest ancestor containing .env without .git")

local nongit_discovered = env_mod.discover_envs(nongit_root, nongit_buf)
check(nongit_discovered["test"] ~= nil, "discover_envs should find .env.test in ancestor without .git")
check(env_mod.get(nongit_buf) == "test", "active environment should be detected as test")

local nongit_flags = env_mod.flags(nongit_buf)
check(#nongit_flags == 2 and nongit_flags[2] == vim.fs.normalize(nongit_env), "flags should point to ancestor .env.test")

pcall(vim.api.nvim_buf_delete, nongit_buf, { force = true })
pcall(vim.fn.delete, nongit_dir, "rf")

-- Cleanup
pcall(vim.fn.delete, temp_dir, "rf")
pcall(vim.api.nvim_buf_delete, test_buf, { force = true })

if #failures > 0 then
  error(("Hurl environment test failed (%d/%d):\n- %s\n"):format(#failures, assertions, table.concat(failures, "\n- ")))
end

print(("Hurl environment test passed: %d assertions"):format(assertions))
