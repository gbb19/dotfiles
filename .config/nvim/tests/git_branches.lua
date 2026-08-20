local branches = require("core.git.branches")

local assertions = 0
local failures = {}

local function check(condition, message)
  assertions = assertions + 1
  if not condition then failures[#failures + 1] = message end
end

local original_system = vim.system
local pending = {}

local function fake_system(command, opts, callback)
  local process = {
    command = command,
    opts = opts,
    killed = false,
    signal = nil,
  }
  function process:kill(signal)
    self.killed = true
    self.signal = signal
  end
  pending[#pending + 1] = { process = process, callback = callback }
  return process
end

local function reset_pending() pending = {} end

local function complete(index, result) pending[index].callback(result) end

local function flush()
  local flushed = false
  vim.schedule(function() flushed = true end)
  check(vim.wait(1000, function() return flushed end, 10), "scheduled Git callback should be delivered")
end

local function wait_for(predicate, message) check(vim.wait(1000, predicate, 10), message) end

local function run_case(callback)
  reset_pending()
  local ok, error = xpcall(callback, debug.traceback)
  if not ok then failures[#failures + 1] = error end
end

vim.system = fake_system

run_case(function()
  local callback_count, items, list_error
  local cancel = branches.list_async("/repo", function(result, error)
    callback_count = (callback_count or 0) + 1
    items, list_error = result, error
  end)

  check(type(cancel) == "function", "async branch listing should return a cancellation function")
  check(#pending == 1, "local branch discovery should start first")
  check(not callback_count, "async branch discovery must not invoke its callback inline")
  check(
    pending[1].process.opts.cwd == "/repo" and pending[1].process.opts.text == true,
    "Git should use cwd and text mode"
  )
  check(
    vim.deep_equal(pending[1].process.command, {
      "git",
      "-c",
      "core.quotepath=false",
      "branch",
      "--no-color",
      "-vv",
      "--sort=-committerdate",
    }),
    "local discovery should use the exact argv without a duplicate git or -C"
  )

  complete(1, { code = 0, stdout = "  local def message\n* main abc [origin/main: ahead 1] message\n", stderr = "" })
  wait_for(function() return #pending == 2 end, "remote discovery should start after local discovery")
  check(not callback_count, "branch listing should wait for the remote result")
  check(
    vim.deep_equal(pending[2].process.command, {
      "git",
      "-c",
      "core.quotepath=false",
      "branch",
      "--no-color",
      "-r",
      "--sort=-committerdate",
    }),
    "remote discovery should use the exact argv without a duplicate git or -C"
  )

  complete(2, { code = 0, stdout = "origin/main\norigin/feature\n", stderr = "" })
  wait_for(function() return callback_count == 1 end, "branch listing should invoke its callback after both results")
  check(list_error == nil, "successful branch listing should not report an error")
  check(#items == 4, "branch listing should preserve all local and remote items")
  check(items[1].branch == "local" and not items[1].is_remote, "local branches should remain first")
  check(items[2].branch == "main" and not items[2].is_remote, "local ordering should remain unchanged")
  check(items[3].branch == "origin/main" and items[3].is_remote, "remote branches should follow local branches")
  check(items[4].branch == "origin/feature" and items[4].is_remote, "remote ordering should remain unchanged")

  complete(2, { code = 0, stdout = "origin/late\n", stderr = "" })
  flush()
  check(callback_count == 1, "branch listing callback should run exactly once")
end)

run_case(function()
  local callback_count, items, list_error
  branches.list_async("/repo", function(result, error)
    callback_count = (callback_count or 0) + 1
    items, list_error = result, error
  end)
  complete(1, { code = 128, stdout = "", stderr = "local refs unavailable" })
  wait_for(function() return #pending == 2 end, "remote discovery should continue after local failure")
  complete(2, { code = 0, stdout = "origin/main\n", stderr = "" })
  wait_for(function() return callback_count == 1 end, "partial branch listing should complete")
  check(#items == 1 and items[1].branch == "origin/main", "remote results should survive local failure")
  check(list_error == nil, "partial success should not report a fatal error")
end)

run_case(function()
  local callback_count, items, list_error
  branches.list_async("/repo", function(result, error)
    callback_count = (callback_count or 0) + 1
    items, list_error = result, error
  end)
  complete(1, { code = 0, stdout = "* main abc message\n", stderr = "" })
  wait_for(function() return #pending == 2 end, "remote discovery should follow a successful local result")
  complete(2, { code = 128, stdout = "", stderr = "remote refs unavailable" })
  wait_for(function() return callback_count == 1 end, "partial branch listing should return local results")
  check(#items == 1 and items[1].branch == "main", "local results should survive remote failure")
  check(list_error == nil, "partial success should not report a fatal error")
end)

run_case(function()
  local callback_count, items, list_error
  branches.list_async("/repo", function(result, error)
    callback_count = (callback_count or 0) + 1
    items, list_error = result, error
  end)
  complete(1, { code = 128, stdout = "", stderr = "local refs unavailable" })
  wait_for(function() return #pending == 2 end, "remote discovery should continue after both-failure local result")
  complete(2, { code = 128, stdout = "", stderr = "remote refs unavailable" })
  wait_for(function() return callback_count == 1 end, "both-failure branch listing should complete")
  check(#items == 0, "both-failure branch listing should return no items")
  check(list_error == "remote refs unavailable", "both failures should report the remote error")
end)

run_case(function()
  local callback_count
  local cancel = branches.list_async("/repo", function() callback_count = (callback_count or 0) + 1 end)
  check(#pending == 1, "cancellation case should start local discovery")
  cancel()
  check(pending[1].process.killed and pending[1].process.signal == 15, "cancellation should terminate active Git")
  complete(1, { code = 0, stdout = "* main abc message\n", stderr = "" })
  flush()
  check(not callback_count and #pending == 1, "cancellation should suppress late callbacks and remote discovery")
  cancel()
end)

run_case(function()
  local callback_count
  local cancel = branches.list_async("/repo", function() callback_count = (callback_count or 0) + 1 end)
  complete(1, { code = 0, stdout = "* main abc message\n", stderr = "" })
  wait_for(function() return #pending == 2 end, "remote discovery should start before remote cancellation")
  cancel()
  check(
    pending[2].process.killed and pending[2].process.signal == 15,
    "remote cancellation should terminate active Git"
  )
  complete(2, { code = 0, stdout = "origin/late\n", stderr = "" })
  flush()
  check(not callback_count and #pending == 2, "remote cancellation should suppress late callbacks")
end)

vim.system = original_system

if #failures > 0 then
  io.stderr:write(
    ("Git branch async test failed (%d/%d):\n- %s\n"):format(#failures, assertions, table.concat(failures, "\n- "))
  )
  vim.cmd("cquit 1")
end

print(("Git branch async test passed: %d assertions"):format(assertions))
