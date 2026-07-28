local M = {}

local filetypes = {
  "javascript",
  "typescript",
  "javascriptreact",
  "typescriptreact",
}

local supported_filetypes = {}
for _, filetype in ipairs(filetypes) do
  supported_filetypes[filetype] = true
end

local function mason_adapter_path()
  local executable = vim.fn.has("win32") == 1 and "js-debug-adapter.cmd" or "js-debug-adapter"
  return vim.fs.joinpath(vim.fn.stdpath("data"), "mason", "bin", executable)
end

function M.resolve_adapter_command()
  local mason_command = mason_adapter_path()
  if vim.fn.executable(mason_command) == 1 then return mason_command end

  local path_command = vim.fn.exepath("js-debug-adapter")
  if path_command ~= "" then return path_command end

  -- Keep the stable Mason shim path so installing the package makes the
  -- existing configuration usable without editing any internal package path.
  return mason_command
end

local function adapter()
  local command = M.resolve_adapter_command()

  return {
    type = "server",
    host = "localhost",
    port = "${port}",
    executable = {
      command = command,
      args = { "${port}" },
      detached = false,
    },
    enrich_config = function(config, on_config)
      if vim.fn.executable(command) ~= 1 then
        require("core.notify").notify(
          "dap_adapter_missing",
          "JavaScript debug adapter is not installed.\nRun :PackLspInstall typescript",
          { title = "DAP" }
        )
        return
      end

      on_config(config)
    end,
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
      autoAttachChildProcesses = true,
    }),
    vim.tbl_deep_extend("force", common, {
      request = "attach",
      name = "Attach to Port 9229 without child process",
      port = 9229,
      autoAttachChildProcesses = false,
    }),
  }
end

function M.fallback_configurations(filetype, cwd)
  if not supported_filetypes[filetype] then return {} end

  local launch_json = vim.fs.joinpath(cwd or vim.fn.getcwd(), ".vscode", "launch.json")
  if vim.uv.fs_stat(launch_json) then return {} end

  return configurations()
end

---@param dap table
function M.setup(dap)
  dap.adapters["pwa-node"] = adapter()
  dap.adapters.node = dap.adapters["pwa-node"]

  dap.providers.configs["dotfiles.node"] = function(bufnr)
    local filetype = vim.b[bufnr]["dap-srcft"] or vim.bo[bufnr].filetype
    return M.fallback_configurations(filetype, vim.fn.getcwd())
  end
end

return M
