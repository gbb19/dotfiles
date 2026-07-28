local M = {}

local filetypes = {
  "javascript",
  "typescript",
  "javascriptreact",
  "typescriptreact",
}

local function adapter()
  return {
    type = "server",
    host = "localhost",
    port = "${port}",
    executable = {
      command = "node",
      args = {
        vim.fn.stdpath("data") .. "/mason/packages/js-debug-adapter/js-debug/src/dapDebugServer.js",
        "${port}",
      },
      detached = false,
    },
  }
end

local function configurations()
  local project = require("core.project")
  local skip_files = project.get_dap_skip_files({ "<node_internals>/**", "**/node_modules/**" })
  local smart_step = project.get_dap_smart_step(true)
  local common = {
    type = "pwa-node",
    cwd = "${workspaceFolder}",
    sourceMaps = true,
    smartStep = smart_step,
    protocol = "inspector",
    skipFiles = skip_files,
    resolveSourceMapLocations = {
      "${workspaceFolder}/**",
      "!**/node_modules/**",
    },
  }

  return {
    vim.tbl_deep_extend("force", common, {
      request = "launch",
      name = "Launch Current File (pwa-node)",
      program = "${file}",
      console = "integratedTerminal",
      outFiles = { "${workspaceFolder}/dist/**/*.js", "${workspaceFolder}/build/**/*.js" },
    }),
    vim.tbl_deep_extend("force", common, {
      request = "attach",
      name = "Attach to Port 9229 with child process",
      port = 9229,
    }),
    vim.tbl_deep_extend("force", common, {
      request = "attach",
      name = "Attach to Port 9229 without child process",
      port = 9229,
      autoAttachChildProcesses = false,
    }),
  }
end

---@param dap table
function M.setup(dap)
  dap.adapters["pwa-node"] = adapter()
  dap.adapters.node = dap.adapters["pwa-node"]

  local js_configurations = configurations()
  for _, filetype in ipairs(filetypes) do
    dap.configurations[filetype] = js_configurations
  end

  local ok, vscode = pcall(require, "dap.ext.vscode")
  if ok then
    vscode.type_to_filetypes.node = { "javascript", "typescript" }
    vscode.type_to_filetypes["pwa-node"] = vim.deepcopy(filetypes)
  end
end

return M
