local failures = {}
local assertions = 0

local function check(condition, message)
  assertions = assertions + 1
  if not condition then failures[#failures + 1] = message end
end

package.loaded["plugins.kulala.request_context"] = nil
local contexts = require("plugins.kulala.request_context")
local uv = vim.uv
local server = assert(uv.new_tcp())
assert(server:bind("127.0.0.1", 0))
local address = assert(server:getsockname())
local clients = {}
local timers = {}

local function close_handle(handle)
  if handle and not handle:is_closing() then handle:close() end
end

assert(server:listen(16, function(error)
  assert(not error, error)
  local client = assert(uv.new_tcp())
  clients[#clients + 1] = client
  assert(server:accept(client))

  local request = ""
  client:read_start(function(read_error, chunk)
    assert(not read_error, read_error)
    if not chunk then return end
    request = request .. chunk

    local header_end = request:find("\r\n\r\n", 1, true)
    if not header_end then return end
    local headers = request:sub(1, header_end - 1)
    local content_length = tonumber(headers:match("[Cc]ontent%-[Ll]ength:%s*(%d+)")) or 0
    local body_start = header_end + 4
    if #request < body_start + content_length - 1 then return end
    client:read_stop()

    local path = headers:match("^%S+%s+(%S+)") or "/unknown"
    local environment = headers:match("\r\n[Xx]%-[Ee]nv:%s*([^\r\n]+)") or "missing"
    local body = request:sub(body_start, body_start + content_length - 1)
    local response_body = table.concat({ path, environment, body }, "|")
    local response = table.concat({
      "HTTP/1.1 200 OK",
      "Content-Type: text/plain",
      "Content-Length: " .. #response_body,
      "Connection: close",
      "",
      response_body,
    }, "\r\n")

    local timer = assert(uv.new_timer())
    timers[#timers + 1] = timer
    timer:start(path == "/a" and 140 or 10, 0, function()
      timer:stop()
      close_handle(timer)
      client:write(response, function()
        client:shutdown(function() close_handle(client) end)
      end)
    end)
  end)
end))

local source_a = vim.api.nvim_create_buf(true, false)
local source_b = vim.api.nvim_create_buf(true, false)
vim.api.nvim_buf_set_name(source_a, "/tmp/kulala-concurrency-a.http")
vim.api.nvim_buf_set_name(source_b, "/tmp/kulala-concurrency-b.http")
local path_a = vim.api.nvim_buf_get_name(source_a)
local path_b = vim.api.nvim_buf_get_name(source_b)
local responses = {}
local completion_order = {}

local function send(path, source_buf, source_path, name, environment, payload)
  contexts.start({
    file = source_path,
    start_line = 1,
    method = "POST",
    name = name,
  }, source_buf)

  vim.system({
    "curl",
    "--max-time",
    "2",
    "--silent",
    "--show-error",
    "--request",
    "POST",
    "--header",
    "X-Env: " .. environment,
    "--data",
    payload,
    ("http://127.0.0.1:%d%s"):format(address.port, path),
  }, { text = true }, function(result)
    vim.schedule(function()
      local response = {
        file = source_path,
        line = 1,
        method = "POST",
        name = name,
        response_code = result.code == 0 and 200 or 0,
        body = result.stdout,
      }
      contexts.attach(response)
      responses[name] = response
      completion_order[#completion_order + 1] = path
    end)
  end)
end

send("/a", source_a, path_a, "Request A", "local-a", "payload-a")
send("/b", source_b, path_b, "Request B", "dev-b", "payload-b")

check(
  vim.wait(3000, function() return #completion_order == 2 end, 10),
  "both concurrent requests should complete against the local mock server"
)
check(
  completion_order[1] == "/b" and completion_order[2] == "/a",
  "the integration fixture should force B to complete before A"
)
check(
  responses["Request A"] and responses["Request A"].body == "/a|local-a|payload-a",
  "request A should retain its own environment header and payload"
)
check(
  responses["Request B"] and responses["Request B"].body == "/b|dev-b|payload-b",
  "request B should retain its own environment header and payload"
)
check(
  responses["Request A"] and responses["Request A"]._kulala_source_buf == source_a,
  "late request A should remain owned by source buffer A"
)
check(
  responses["Request B"] and responses["Request B"]._kulala_source_buf == source_b,
  "early request B should remain owned by source buffer B"
)
check(
  responses["Request A"] and responses["Request A"]._kulala_source_path == vim.fs.normalize(path_a),
  "request A should retain its source path"
)
check(
  responses["Request B"] and responses["Request B"]._kulala_source_path == vim.fs.normalize(path_b),
  "request B should retain its source path"
)
check(#contexts._test.pending == 0, "completed concurrent requests should leave no pending ownership records")

close_handle(server)
for _, timer in ipairs(timers) do
  close_handle(timer)
end
for _, client in ipairs(clients) do
  close_handle(client)
end
for _, bufnr in ipairs({ source_a, source_b }) do
  if vim.api.nvim_buf_is_valid(bufnr) then vim.api.nvim_buf_delete(bufnr, { force = true }) end
end

if #failures > 0 then
  io.stderr:write(
    ("Kulala concurrency integration failed (%d/%d):\n- %s\n"):format(
      #failures,
      assertions,
      table.concat(failures, "\n- ")
    )
  )
  vim.cmd("cquit 1")
end

print(("Kulala concurrency integration passed: %d assertions"):format(assertions))
