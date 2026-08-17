local failures = {}
local assertions = 0

local function check(condition, message)
  assertions = assertions + 1
  if not condition then failures[#failures + 1] = message end
end

local test_root = vim.fn.tempname()
local project_a = test_root .. "/project-a"
local project_b = test_root .. "/project-b"
vim.fn.mkdir(project_a .. "/requests/nested", "p")
vim.fn.mkdir(project_b .. "/requests", "p")
vim.fn.writefile({ "{}" }, project_a .. "/http-client.env.json")
vim.fn.writefile({ "{}" }, project_b .. "/http-client.env.json")
local function normalized(path)
  return vim.fs.normalize(vim.uv.fs_realpath(path) or vim.fn.fnamemodify(path, ":p"))
end

local original_environment = package.loaded["plugins.kulala.environment"]
local original_upstream = package.loaded["plugins.kulala.upstream"]
local original_project_environments = vim.g.KulalaProjectEnvironments
local activations = {}

local function catalog_for(bufnr)
  local path = vim.api.nvim_buf_get_name(bufnr)
  if path:find("/project%-a/", 1) then
    return {
      dev = { URL = "http://dev-a.test" },
      ["local"] = { URL = "http://local-a.test" },
    }
  end
  return {
    production = { URL = "http://prod-b.test" },
    staging = { URL = "http://staging-b.test" },
  }
end

package.loaded["plugins.kulala.upstream"] = {
  config = function() return { default_env = "local" } end,
  refresh_environment_catalog = function(bufnr, _, callback)
    callback(catalog_for(bufnr))
    return true
  end,
  invalidate_environment_catalog = function() return true end,
  select_environment = function(environment)
    activations[#activations + 1] = {
      bufnr = vim.api.nvim_get_current_buf(),
      environment = environment,
    }
    return true
  end,
  clear_environment = function() end,
}
package.loaded["plugins.kulala.environment"] = nil

local environment = require("plugins.kulala.environment")
local inspect_buffer = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_set_name(inspect_buffer, "kulala://inspect")
vim.bo[inspect_buffer].filetype = "http"
check(
  not environment._test.is_request_buffer(inspect_buffer),
  "Kulala-generated HTTP floats should not trigger project environment loading"
)
vim.api.nvim_buf_delete(inspect_buffer, { force = true })
local source_a = vim.api.nvim_create_buf(true, false)
local source_a_nested = vim.api.nvim_create_buf(true, false)
local source_b = vim.api.nvim_create_buf(true, false)
vim.api.nvim_buf_set_name(source_a, project_a .. "/requests/a.http")
vim.api.nvim_buf_set_name(source_a_nested, project_a .. "/requests/nested/other.http")
vim.api.nvim_buf_set_name(source_b, project_b .. "/requests/b.http")
vim.bo[source_a].filetype = "http"
vim.bo[source_a_nested].filetype = "http"
vim.bo[source_b].filetype = "http"

local key_a = environment._test.project_key(source_a)
local key_a_nested = environment._test.project_key(source_a_nested)
local key_b = environment._test.project_key(source_b)
check(key_a == normalized(project_a), "project A should be rooted at its nearest environment file")
check(environment.project_root(source_a) == key_a, "public project root should match environment ownership")
check(key_a_nested == key_a, "nested request files should share the same project environment root")
check(key_b == normalized(project_b), "project B should have an independent environment root")

vim.g.KulalaProjectEnvironments = {
  [key_b] = "local",
}

vim.api.nvim_set_current_buf(source_a)
environment.refresh(source_a, false)
check(
  vim.wait(500, function() return environment.get(source_a) == "local" end),
  "project A should select its real default environment"
)
check(environment.set(source_a, "dev"), "a real project A environment should be selectable")
check(environment.get(source_a) == "dev", "project A should remember its own selected environment")

vim.api.nvim_set_current_buf(source_b)
environment.refresh(source_b, false)
check(
  vim.wait(500, function() return environment.get(source_b) == "staging" end),
  "a stale project B selection should fall back to a real non-production environment"
)
check(
  vim.g.KulalaProjectEnvironments[key_b] == "staging",
  "stale persisted project state should be repaired"
)
check(environment.set(source_b, "production"), "project B should allow an explicit production selection")

vim.api.nvim_set_current_buf(source_a)
environment.activate(source_a)
check(
  activations[#activations].bufnr == source_a and activations[#activations].environment == "dev",
  "entering project A should activate only project A's selected environment"
)
vim.api.nvim_set_current_buf(source_b)
environment.activate(source_b)
check(
  activations[#activations].bufnr == source_b and activations[#activations].environment == "production",
  "entering project B should restore only project B's selected environment"
)

local callback_buf
local callback_environment
environment.with_active(source_a, function()
  callback_buf = vim.api.nvim_get_current_buf()
  callback_environment = activations[#activations].environment
end)
check(callback_buf == source_a, "environment-sensitive commands should execute in their source buffer")
check(callback_environment == "dev", "environment-sensitive commands should activate the source project's environment")
check(
  vim.api.nvim_get_current_buf() == source_b,
  "activating a background source should restore the user's current buffer"
)
check(
  activations[#activations].bufnr == source_b and activations[#activations].environment == "production",
  "a background command should restore the visible buffer's upstream environment"
)

vim.api.nvim_set_current_buf(source_a_nested)
environment.refresh(source_a_nested, false)
check(
  vim.wait(500, function() return environment.get(source_a_nested) == "dev" end),
  "another request buffer in project A should inherit project A's persisted selection"
)

local original_select = vim.ui.select
vim.ui.select = function(items, _, callback)
  check(vim.tbl_contains(items, "local"), "the environment picker should list the source project's catalog")
  callback("local")
end
environment.select(source_a_nested)
check(environment.get(source_a_nested) == "local", "the project-aware picker should update its source buffer")
check(
  environment.get(source_a) == "local",
  "the project-aware picker should update other loaded buffers under the same environment root"
)
check(
  vim.g.KulalaProjectEnvironments[key_a] == "local",
  "the project-aware picker should persist the selection by environment root"
)
check(
  environment._test.choose({
    ["$kulalaShared"] = {},
    ["production-us"] = {},
    test = {},
  }, "missing", "missing") == "test",
  "automatic fallback should ignore shared metadata and prefer non-production names"
)
vim.ui.select = original_select

for _, bufnr in ipairs({ source_a, source_a_nested, source_b }) do
  if vim.api.nvim_buf_is_valid(bufnr) then vim.api.nvim_buf_delete(bufnr, { force = true }) end
end
vim.g.KulalaProjectEnvironments = original_project_environments
package.loaded["plugins.kulala.environment"] = original_environment
package.loaded["plugins.kulala.upstream"] = original_upstream
vim.fn.delete(test_root, "rf")

if #failures > 0 then
  io.stderr:write(("Kulala environment test failed (%d/%d):\n- %s\n"):format(
    #failures,
    assertions,
    table.concat(failures, "\n- ")
  ))
  vim.cmd("cquit 1")
end

print(("Kulala environment test passed: %d assertions"):format(assertions))
