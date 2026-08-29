local failures = {}
local assertions = 0

local function check(condition, message)
  assertions = assertions + 1
  if not condition then failures[#failures + 1] = message end
end

local dependencies = {
  "kulala",
  "kulala.api",
  "kulala.cmd.kulala_core_bridge",
  "kulala.config",
  "kulala.db",
  "kulala.ui",
  "kulala.ui.env_manager",
  "kulala.ui.markdown",
  "kulala.ui.utils",
  "plugins.kulala.upstream",
}
local originals = {}
for _, name in ipairs(dependencies) do
  originals[name] = package.loaded[name]
end

local subscribed
local highlighted
local closed = 0
local invalidated = 0
local selected = "dev"
local manager_buf
local db = { selected_env = "dev" }
local markdown = { format_body_view = function() end }
local inspected_buf

package.loaded["kulala"] = {
  get_selected_env = function() return selected end,
  set_selected_env = function(environment) selected = environment end,
}
package.loaded["kulala.cmd.kulala_core_bridge"] = {
  inspect_request_at_cursor = function(bufnr)
    inspected_buf = bufnr
    return { "GET https://example.test" }
  end,
}
package.loaded["kulala.api"] = {
  on = function(event, callback) subscribed = { event = event, callback = callback } end,
}
package.loaded["kulala.config"] = {
  get = function() return { default_env = "local" } end,
}
package.loaded["kulala.db"] = {
  update = function() return db end,
}
package.loaded["kulala.ui"] = {
  close_kulala_buffer = function() closed = closed + 1 end,
}
package.loaded["kulala.ui.env_manager"] = {
  refresh_async = function(force, callback)
    manager_buf = vim.api.nvim_get_current_buf()
    callback({ dev = {} }, force)
  end,
  invalidate_cache = function() invalidated = invalidated + 1 end,
}
package.loaded["kulala.ui.markdown"] = markdown
package.loaded["kulala.ui.utils"] = {
  highlight_request = function(request) highlighted = request end,
}
package.loaded["plugins.kulala.upstream"] = nil

local upstream = require("plugins.kulala.upstream")
check(upstream.config().default_env == "local", "adapter should expose Kulala configuration")
check(upstream.on_after_request(function() end), "adapter should subscribe through the public event API")
check(subscribed and subscribed.event == "after_request", "adapter should use the after_request event")

local request = { method = "GET" }
check(upstream.highlight_request(request), "adapter should invoke request highlighting when available")
check(highlighted == request, "adapter should preserve the highlighted request")
check(upstream.close_response_ui(), "adapter should close the transient response UI when available")
check(closed == 1, "adapter should invoke the transient response close exactly once")
local source = vim.api.nvim_create_buf(false, true)
local inspected_lines = upstream.inspect_request_lines(source)
check(inspected_buf == source, "adapter should inspect the requested source buffer")
check(
  inspected_lines and inspected_lines[1] == "GET https://example.test",
  "adapter should return resolved request lines"
)
local inspect_buf = vim.api.nvim_create_buf(false, true)
vim.api.nvim_buf_set_name(inspect_buf, "kulala://inspect")
check(upstream.inspection_buffer() == inspect_buf, "adapter should resolve the inspection scratch buffer")
check(upstream.close_inspection(inspect_buf), "adapter should close the matching inspection buffer")
check(not vim.api.nvim_buf_is_valid(inspect_buf), "closing inspection should delete its scratch buffer")

local catalog
check(
  upstream.refresh_environment_catalog(source, true, function(value) catalog = value end),
  "adapter should refresh the environment catalog"
)
check(manager_buf == source, "environment internals should run in the requested source buffer")
check(catalog and catalog.dev, "adapter should return the refreshed catalog")
check(upstream.invalidate_environment_catalog(), "adapter should invalidate the environment cache")
check(invalidated == 1, "adapter should invoke cache invalidation exactly once")
check(upstream.selected_environment() == "dev", "adapter should expose the selected environment")
check(upstream.select_environment("local"), "adapter should select an environment")
check(selected == "local", "adapter should pass the environment name upstream")
check(upstream.markdown() == markdown, "adapter should expose the Markdown formatter capability")

vim.g.kulala_selected_env = "local"
upstream.clear_environment()
check(vim.g.kulala_selected_env == nil and db.selected_env == nil, "adapter should clear stale upstream selection")

package.loaded["kulala.ui.env_manager"] = {}
local unavailable_error
check(
  not upstream.refresh_environment_catalog(source, false, function(_, error) unavailable_error = error end),
  "adapter should fail gracefully when an internal environment capability disappears"
)
check(
  type(unavailable_error) == "string" and unavailable_error ~= "",
  "a missing internal capability should provide a diagnostic"
)

vim.api.nvim_buf_delete(source, { force = true })
for _, name in ipairs(dependencies) do
  package.loaded[name] = originals[name]
end

if #failures > 0 then
  io.stderr:write(
    ("Kulala upstream adapter test failed (%d/%d):\n- %s\n"):format(
      #failures,
      assertions,
      table.concat(failures, "\n- ")
    )
  )
  vim.cmd("cquit 1")
end

print(("Kulala upstream adapter test passed: %d assertions"):format(assertions))
