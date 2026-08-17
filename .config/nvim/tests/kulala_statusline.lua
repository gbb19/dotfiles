local failures = {}
local assertions = 0

local function check(condition, message)
  assertions = assertions + 1
  if not condition then failures[#failures + 1] = message end
end

local original_buf = vim.api.nvim_get_current_buf()
local original_selected_env = vim.g.kulala_selected_env
local original_project_environments = vim.g.KulalaProjectEnvironments
local original_env_manager = package.loaded["kulala.ui.env_manager"]
local statusline = require("plugins.kulala.statusline")

package.loaded["kulala.ui.env_manager"] = {
  refresh_async = function(_, callback)
    callback({
      ["Penstock-Dev"] = { URL = "https://dev.example.test" },
      production = { URL = "https://prod.example.test" },
    }, nil)
  end,
  invalidate_cache = function() end,
}
vim.g.kulala_selected_env = "local"
vim.g.KulalaProjectEnvironments = { ["/tmp"] = "local" }

local request_buf = vim.api.nvim_create_buf(false, true)
vim.api.nvim_set_current_buf(request_buf)
vim.api.nvim_buf_set_name(request_buf, "/tmp/kulala-statusline.http")
vim.bo[request_buf].filetype = "http"

local loaded, load_error = pcall(require, "plugins.kulala")
check(loaded, "Kulala configuration failed to load: " .. tostring(load_error))

if loaded then
  check(
    vim.wait(500, function() return statusline.environment() == "Penstock-Dev" end),
    "a persisted environment missing from the project catalog should fall back to a real environment"
  )
  check(
    require("plugins.kulala.environment").get(request_buf) == "Penstock-Dev",
    "environment validation should replace the stale persisted selection"
  )
  check(
    require("kulala").get_selected_env() == "Penstock-Dev",
    "environment validation should apply the repaired selection upstream"
  )
  local choose = require("plugins.kulala.environment")._test.choose
  check(
    choose({ production = {}, dev = {} }, "local", "local") == "dev",
    "automatic fallback should prefer a non-production environment"
  )
  check(
    choose({ production = {} }, "local", "local") == "production",
    "automatic fallback should still use production when it is the only real environment"
  )
  check(choose({}, "local", "local") == nil, "an empty catalog should not retain a stale environment")

  local environments = require("plugins.kulala.environment")
  environments.set(request_buf, "Penstock-Dev")
  check(statusline.environment() == "Penstock-Dev", "statusline should read the selected Kulala environment")
  check(statusline.status() == "ENV Penstock-Dev", "statusline should label the active environment")
  check(statusline.color() == "DiagnosticInfo", "non-production environments should use the info highlight")

  local lualine_config = require("lualine").get_config()
  local configured = vim.iter(lualine_config.sections.lualine_x):any(function(component)
    return type(component) == "table"
      and component[1] == statusline.status
      and component.color == statusline.color
  end)
  check(configured, "lualine_x should contain the lazy-safe Kulala environment component")

  require("lualine").refresh({ place = { "statusline" } })
  vim.wait(100)
  local rendered = vim.api.nvim_eval_statusline(vim.o.statusline, {
    winid = vim.api.nvim_get_current_win(),
  }).str
  check(rendered:find("ENV Penstock-Dev", 1, true) ~= nil, "rendered lualine should show the active environment")

  environments.set(request_buf, "production")
  check(statusline.status() == "ENV production", "statusline should update after environment changes")
  check(
    require("kulala").get_selected_env() == "production",
    "project selection should be applied to Kulala's buffer-local environment"
  )
  check(statusline.color() == "DiagnosticError", "production-like environments should use the error highlight")

  vim.bo[request_buf].filetype = "rest"
  check(statusline.status() == "ENV production", "REST buffers should show the Kulala environment")

  vim.bo[request_buf].filetype = "lua"
  check(statusline.environment() == nil, "non-HTTP buffers should not resolve a Kulala environment")
  check(statusline.status() == "", "non-HTTP buffers should hide the Kulala component")
end

vim.g.kulala_selected_env = original_selected_env
vim.g.KulalaProjectEnvironments = original_project_environments
package.loaded["kulala.ui.env_manager"] = original_env_manager
vim.api.nvim_set_current_buf(original_buf)
vim.api.nvim_buf_delete(request_buf, { force = true })

if #failures > 0 then
  io.stderr:write(("Kulala statusline test failed (%d/%d):\n- %s\n"):format(
    #failures,
    assertions,
    table.concat(failures, "\n- ")
  ))
  vim.cmd("cquit 1")
end

print(("Kulala statusline test passed: %d assertions"):format(assertions))
