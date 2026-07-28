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
check(
  vim.fs.basename(adapter.executable.command):match("^js%-debug%-adapter") ~= nil,
  "the adapter should use the public js-debug-adapter executable"
)
check(
  not adapter.executable.command:find(vim.fs.joinpath("mason", "packages"), 1, true),
  "the adapter must not depend on Mason's internal package layout"
)
check(type(adapter.enrich_config) == "function", "the adapter should validate its executable before launch")

local enriched
adapter.enrich_config({ name = "test" }, function(config) enriched = config end)
if vim.fn.executable(adapter.executable.command) == 1 then
  check(enriched and enriched.name == "test", "an installed adapter should pass configuration through")
else
  check(enriched == nil, "a missing adapter should abort safely")
end

check(dap.adapters.node == adapter, "the legacy node adapter should share the safe pwa-node definition")

for _, module in ipairs({
  "plugins.dap.integrations",
  "plugins.dap.node",
  "plugins.dap.ui",
  "plugins.dap.virtual_text",
}) do
  check(package.loaded[module] ~= nil, module .. " should be loaded by the DAP entrypoint")
end

check(package.loaded["plugins.overseer"] ~= nil, "DAP should load its Overseer integration deterministically")
check(package.loaded.overseer ~= nil, "Overseer should be available when DAP integration is enabled")

local node = require("plugins.dap.node")
local temp_root = vim.fn.tempname()
vim.fn.mkdir(temp_root, "p")

local configurations = node.fallback_configurations("typescript", temp_root)
check(#configurations == 3, "Node debugging should retain all launch and attach configurations")
check(
  configurations[1].request == "launch"
    and configurations[2].autoAttachChildProcesses == true
    and configurations[3].autoAttachChildProcesses == false,
  "Node configurations should define child-process attach behavior explicitly"
)
check(
  vim.deep_equal(configurations[1].outFiles, {
    "${workspaceFolder}/dist/**/*.js",
    "${workspaceFolder}/build/**/*.js",
  }),
  "the existing outFiles behavior should remain unchanged"
)
for _, configuration in ipairs(configurations) do
  check(configuration.protocol == nil, "Node configurations should not use the obsolete protocol option")
end

check(
  #node.fallback_configurations("lua", temp_root) == 0,
  "the Node fallback should ignore unrelated filetypes"
)

local vscode_dir = vim.fs.joinpath(temp_root, ".vscode")
vim.fn.mkdir(vscode_dir, "p")
vim.fn.writefile({ [[{"version":"0.2.0","configurations":[]}]] }, vim.fs.joinpath(vscode_dir, "launch.json"))
check(
  #node.fallback_configurations("typescript", temp_root) == 0,
  "project launch.json configurations should replace the built-in fallback"
)
check(
  type(dap.providers.configs["dotfiles.node"]) == "function",
  "Node fallbacks should be registered through the public provider API"
)
check(
  dap.configurations.typescript == nil,
  "fallback configurations should not be duplicated in the global provider"
)

vim.fn.delete(temp_root, "rf")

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
