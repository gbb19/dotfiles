require("plugins.dap")

local dap = require("dap")
local assertions = 0

local function check(condition, message)
  assertions = assertions + 1
  if not condition then error(message, 2) end
end

local adapter = dap.adapters["pwa-node"]
check(type(adapter) == "table", "pwa-node adapter should be configured")
check(adapter.type == "server", "pwa-node should use a server adapter")
check(
  adapter.executable and adapter.executable.detached == false,
  "the local adapter should remain attached to Neovim"
)
check(dap.adapters.node == adapter, "the legacy node adapter should share the safe pwa-node definition")

for _, module in ipairs({
  "plugins.dap.integrations",
  "plugins.dap.node",
  "plugins.dap.ui",
  "plugins.dap.virtual_text",
}) do
  check(package.loaded[module] ~= nil, module .. " should be loaded by the DAP entrypoint")
end

local configurations = dap.configurations.typescript
check(#configurations == 3, "Node debugging should retain all launch and attach configurations")
check(
  configurations[1].request == "launch"
    and configurations[2].autoAttachChildProcesses == nil
    and configurations[3].autoAttachChildProcesses == false,
  "Node configurations should preserve launch and child-process attach behavior"
)
check(
  dap.configurations.javascript == configurations
    and dap.configurations.javascriptreact == configurations
    and dap.configurations.typescriptreact == configurations,
  "all JavaScript and TypeScript filetypes should share one configuration source"
)

check(
  dap.listeners.after.event_terminated["dap_cleanup"] == nil,
  "terminated events must not kill processes by network port"
)
check(
  dap.listeners.after.event_exited["dap_cleanup"] == nil,
  "exited events must leave adapter cleanup to nvim-dap"
)

local has_custom_cleanup = pcall(vim.api.nvim_get_autocmds, { group = "DAPCleanup" })
check(not has_custom_cleanup, "the unsafe custom DAPCleanup autocmd group must not exist")

local native_exit = vim.api.nvim_get_autocmds({ event = "ExitPre", group = "dap.exit" })
check(#native_exit > 0, "nvim-dap should retain its native session cleanup on exit")

local sources = { "lua/plugins/dap.lua" }
vim.list_extend(sources, vim.fs.find(function(name) return name:match("%.lua$") end, {
  path = "lua/plugins/dap",
  type = "file",
  limit = math.huge,
}))
local source = table.concat(vim.iter(sources):map(function(path)
  return table.concat(vim.fn.readfile(path), "\n")
end):totable(), "\n")
check(not source:find("cleanup_dap_process", 1, true), "DAP config must not restore port-based cleanup")
check(not source:find('"lsof"', 1, true), "DAP config must never select adapter processes with lsof")
check(not source:find('"fuser"', 1, true), "DAP config must never kill every process using a debug port")

print(("DAP configuration passed: %d assertions"):format(assertions))
