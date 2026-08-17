local lifecycle = require("core.workspace_lsp")
local assertions = 0

local function check(condition, message)
  assertions = assertions + 1
  if not condition then error(message, 2) end
end

local temp_root = vim.fn.tempname()
local closed_root = vim.fs.joinpath(temp_root, "repo-worktree")
local nested_root = vim.fs.joinpath(closed_root, "packages", "app")
local active_root = vim.fs.joinpath(temp_root, "repo-active")
vim.fn.mkdir(nested_root, "p")
vim.fn.mkdir(active_root, "p")
closed_root = vim.uv.fs_realpath(closed_root)
nested_root = vim.uv.fs_realpath(nested_root)
active_root = vim.uv.fs_realpath(active_root)

local function client(root, opts)
  opts = opts or {}
  local value = {
    root_dir = root,
    workspace_folders = opts.workspace_folders,
    attached_buffers = opts.attached_buffers or {},
    exit_timeout = opts.exit_timeout or 250,
    stopped = opts.stopped or false,
    stop_calls = 0,
  }
  function value:is_stopped() return self.stopped end
  function value:stop(timeout)
    self.stop_calls = self.stop_calls + 1
    self.stop_timeout = timeout
    self.stopped = true
  end
  return value
end

local exact = client(closed_root, { exit_timeout = 400 })
local nested = client(nested_root)
local attached = client(closed_root, { attached_buffers = { [17] = "typescript" } })
local unrelated = client(active_root)
local rootless = client(nil)
local already_stopped = client(closed_root, { stopped = true })
local shared = client(closed_root, {
  workspace_folders = {
    { uri = vim.uri_from_fname(closed_root), name = "closed" },
    { uri = vim.uri_from_fname(active_root), name = "active" },
  },
})

local clients = { exact, nested, attached, unrelated, rootless, already_stopped, shared }
local stopped = lifecycle.stop_orphaned(closed_root, { clients = clients })
check(stopped == 2, "only idle clients owned exclusively by the closed root should stop")
check(exact.stop_calls == 1, "the exact-root client should stop")
check(exact.stop_timeout == 400, "client shutdown should preserve its configured exit timeout")
check(nested.stop_calls == 1, "a nested package-root client should stop with its workspace")
check(attached.stop_calls == 0, "a client with attached buffers must remain alive")
check(unrelated.stop_calls == 0, "a different workspace client must remain alive")
check(rootless.stop_calls == 0, "a process-wide rootless client must remain alive")
check(already_stopped.stop_calls == 0, "an already stopped client must not be stopped twice")
check(shared.stop_calls == 0, "a multi-folder client shared outside the closed root must remain alive")

local active = client(closed_root)
local active_stopped = lifecycle.stop_orphaned(closed_root, {
  clients = { active },
  root_active = function(root) return root == closed_root end,
})
check(active_stopped == 0, "an existing workspace tab should suppress LSP cleanup")
check(active.stop_calls == 0, "an active root's idle client should remain reusable")

local exit_client = client(closed_root)
local already_exit_client = client(closed_root, { stopped = true })
local exit_stopped = lifecycle.stop_all({ clients = { exit_client, already_exit_client }, grace_period_ms = 0 })
check(exit_stopped == 1, "process exit should stop every active LSP client")
check(exit_client.stop_calls == 1, "process exit should request LSP shutdown")
check(exit_client.stop_timeout == false, "process exit should try graceful LSP shutdown first")
check(already_exit_client.stop_calls == 0, "process exit should skip stopped LSP clients")

vim.fn.delete(temp_root, "rf")
print(("Workspace LSP lifecycle tests passed: %d assertions"):format(assertions))
