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
  "plugins.kulala.environment",
  "plugins.kulala.progress",
  "plugins.kulala.request_context",
  "plugins.kulala.upstream",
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
package.loaded["plugins.kulala.environment"] = {
  get = function() return "dev" end,
}

package.loaded["plugins.kulala.request_context"] = nil
package.loaded["plugins.kulala.upstream"] = nil
package.loaded["plugins.kulala.progress"] = nil
local progress = require("plugins.kulala.progress")
local request_context = require("plugins.kulala.request_context")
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

local source_buf = vim.api.nvim_create_buf(true, false)
vim.api.nvim_buf_set_name(source_buf, "/tmp/kulala-progress-source.http")
vim.api.nvim_set_current_buf(source_buf)
progress.start({ method = "get", name = "List", file = "/tmp/a.http", start_line = 3 })
progress.start({ method = "delete", name = "Remove", file = "/tmp/a.http", start_line = 10 })
check(#created[2].reports == 0, "starting another request should not report the previous request as stopped")
check(created[2].finished == false, "starting another request should keep the previous progress handle active")
check(
  created[3].options.message == "Sending DELETE · Remove...",
  "concurrent requests should keep their own method and name"
)

local delete_response = {
  method = "delete",
  name = "Remove",
  file = "/tmp/a.http",
  line = 10,
  response_code = 204,
}
progress.complete({ response = delete_response })
check(created[3].finished == true, "an out-of-order completion should finish its matching request handle")
check(created[2].finished == false, "completing the newer request should not finish the older request handle")
check(
  delete_response._kulala_source_buf == source_buf,
  ("a completed response should retain its source buffer (got %s, expected %s)"):format(
    tostring(delete_response._kulala_source_buf),
    tostring(source_buf)
  )
)
check(
  delete_response._kulala_source_path == vim.fs.normalize(vim.api.nvim_buf_get_name(source_buf)),
  ("a completed response should retain its source path (got %s)"):format(
    tostring(delete_response._kulala_source_path)
  )
)

progress.complete({
  response = {
    method = "get",
    name = "List",
    file = "/tmp/a.http",
    line = 3,
    response_code = 200,
  },
})
check(created[2].finished == true, "the older request should finish when its own response arrives")

local pending_before_timeout = #request_context._test.pending
local timed_record = progress.start({
  method = "patch",
  name = "Slow",
  file = "/tmp/a.http",
  start_line = 20,
})
progress._test.timeout(timed_record)
check(created[4].finished == true, "a timeout should finish only the matching Fidget handle")
check(
  #request_context._test.pending == pending_before_timeout + 1,
  "a Fidget timeout should retain durable request ownership"
)
local late_response = {
  method = "patch",
  name = "Slow",
  file = "/tmp/a.http",
  line = 20,
  response_code = 200,
}
progress.complete({ response = late_response })
check(
  late_response._kulala_source_buf == source_buf,
  "a response arriving after the Fidget timeout should retain its source buffer"
)
check(
  #request_context._test.pending == pending_before_timeout,
  "a late response should retire its durable request context"
)

local graphql_record = progress.start({
  method = "graphql",
  name = "Report",
  file = "/tmp/a.http",
  start_line = 30,
})
local graphql_response = {
  method = "post",
  name = "Report",
  file = "/tmp/a.http",
  line = 30,
  response_code = 200,
}
progress.complete({ response = graphql_response })
check(
  created[5].finished and graphql_response._kulala_context_id == graphql_record.context.id,
  "a GraphQL request should match the POST transport response from kulala-core"
)

local unmatched = request_context.start({
  method = "get",
  name = "Owned",
  file = "/tmp/a.http",
  start_line = 40,
}, source_buf)
check(
  request_context.attach({
    method = "post",
    name = "Unrelated",
    file = "/tmp/other.http",
    line = 1,
  }) == nil,
  "an identified unrelated response must not steal another request's ownership"
)
check(
  #request_context._test.pending == pending_before_timeout + 1,
  "an unmatched request context should remain pending"
)
unmatched.expires_at = 0
request_context._test.prune()
check(
  #request_context._test.pending == pending_before_timeout,
  "expired ownership should be pruned without retaining one timer per request"
)
vim.api.nvim_buf_delete(source_buf, { force = true })

for _, name in ipairs(dependency_names) do
  package.loaded[name] = originals[name]
end

if #failures > 0 then
  io.stderr:write(("Kulala progress test failed (%d/%d):\n- %s\n"):format(
    #failures,
    assertions,
    table.concat(failures, "\n- ")
  ))
  vim.cmd("cquit 1")
end

print(("Kulala progress test passed: %d assertions"):format(assertions))
