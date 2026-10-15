local M = {}

---@return string? command
function M.resolve_adapter_command()
  local command = vim.fn.exepath("debugpy-adapter")
  return command ~= "" and command or nil
end

---Resolve at launch, keeping the adapter's environment separate from the debuggee.
---@param config table
---@return table? config
function M.prepare(config)
  local environment = require("plugins.python.environment")
  local root = environment.workspace_for_path(config.cwd or environment.root())
  local selected, err = environment.resolve(root)
  if not selected then
    require("core.notify").notify("python_tool_missing", err, { title = "Python Debug" })
    return nil
  end
  config = vim.deepcopy(config)
  config.cwd = config.cwd or selected.root
  if not config.pythonPath then
    config.pythonPath = selected.python
    if selected.venv then config.env = vim.tbl_extend("force", environment.child_env(selected), config.env or {}) end
  end
  return config
end

---@param dap table
function M.setup(dap)
  dap.adapters.python = function(callback, config)
    local command = M.resolve_adapter_command()
    if not command then
      require("core.notify").notify(
        "python_tool_missing",
        "debugpy-adapter is not on PATH. Add debugpy to your Nix/direnv environment.",
        { title = "Python Debug" }
      )
      return
    end
    callback({
      type = "executable",
      command = command,
      options = { source_filetype = "python" },
      enrich_config = function(launch, on_config)
        local prepared = M.prepare(launch)
        if prepared then on_config(prepared) end
      end,
    })
  end

  local function root() return require("plugins.python.environment").root() end
  dap.configurations.python = {
    {
      type = "python",
      request = "launch",
      name = "Python: Current File",
      program = "${file}",
      cwd = root,
      console = "integratedTerminal",
      justMyCode = true,
    },
    {
      type = "python",
      request = "launch",
      name = "Python: Pytest",
      module = "pytest",
      args = { "-q" },
      cwd = root,
      console = "integratedTerminal",
      justMyCode = true,
    },
  }
end

return M
