local failures = {}
local assertions = 0

local function check(condition, message)
  assertions = assertions + 1
  if not condition then failures[#failures + 1] = message end
end

local dependency_names = {
  "fidget.progress",
  "kulala",
  "kulala.api",
  "kulala.config",
  "kulala.ui.utils",
}
local originals = {}
for _, name in ipairs(dependency_names) do
  originals[name] = package.loaded[name]
end

local created = {}
local after_request_callbacks = {}
local highlighted_request

package.loaded["fidget.progress"] = {
  handle = {
    create = function(options)
      local handle = {
        options = options,
        reports = {},
        finished = false,
      }
      function handle:report(report)
        self.reports[#self.reports + 1] = report
      end
      function handle:finish()
        self.finished = true
      end
      created[#created + 1] = handle
      return handle
    end,
  },
}
package.loaded["kulala"] = {
  get_selected_env = function() return "dev" end,
}
package.loaded["kulala.config"] = {
  get = function() return { kulala_core = { timeout = 0 } } end,
}
package.loaded["kulala.ui.utils"] = {
  highlight_request = function(request) highlighted_request = request end,
}
package.loaded["kulala.api"] = {
  on = function(event, callback)
    check(event == "after_request", "progress should subscribe to Kulala's public after_request event")
    after_request_callbacks[#after_request_callbacks + 1] = callback
  end,
}

package.loaded["plugins.kulala.progress"] = nil
local progress = require("plugins.kulala.progress")
progress.setup()
progress.setup()

check(#after_request_callbacks == 1, "progress setup should register exactly one completion callback")

local request = { method = "post", name = "Create user" }
check(progress.before_request(request) == true, "before_request should allow request execution")
check(highlighted_request == request, "custom before_request hook should preserve Kulala's request flash")
check(#created == 1, "before_request should create one Fidget progress handle")
check(created[1].options.title == "HTTP [dev]", "Fidget title should include the selected environment")
check(
  created[1].options.message == "Sending POST · Create user...",
  "Fidget message should include request method and name"
)
check(created[1].options.lsp_client.name == "Kulala", "Fidget progress should be grouped under Kulala")

after_request_callbacks[1]({
  response = {
    method = "post",
    response_code = 201,
    duration = 125e6,
  },
})

check(created[1].reports[1].message == "POST · 201 · 125ms", "completion should report method, status, and duration")
check(created[1].finished == true, "completion should finish the Fidget progress handle")

progress.start({ method = "get" })
progress.start({ method = "delete" })
check(created[2].reports[1].message == "Stopped", "a replacement request should close the previous progress handle")
check(created[2].finished == true, "a replaced progress handle should be finished")
check(created[3].options.message == "Sending DELETE request...", "unnamed requests should still identify their method")

for _, name in ipairs(dependency_names) do
  package.loaded[name] = originals[name]
end
package.loaded["plugins.kulala.progress"] = nil

if #failures > 0 then
  io.stderr:write(("Kulala progress test failed (%d/%d):\n- %s\n"):format(
    #failures,
    assertions,
    table.concat(failures, "\n- ")
  ))
  vim.cmd("cquit 1")
end

print(("Kulala progress test passed: %d assertions"):format(assertions))
