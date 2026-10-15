local M = {}
local warned = {}

local function notify(key, detail) require("core.notify").notify(key, detail, { title = "Python" }) end

---@param path string
---@return string
function M.canonical(path)
  local absolute = vim.fs.normalize(vim.fn.fnamemodify(path, ":p"))
  return vim.uv.fs_realpath(absolute) or absolute
end

---@return string
function M.root() return M.canonical(assert(require("core.workspace_security").current_root())) end

---@param directory string
---@return string? interpreter
function M.venv_python(directory)
  if vim.fn.filereadable(vim.fs.joinpath(directory, "pyvenv.cfg")) ~= 1 then return nil end
  local relative = vim.fn.has("win32") == 1 and { "Scripts", "python.exe" } or { "bin", "python" }
  -- Do not realpath the executable: a venv's Python can be a symlink to Nix.
  local python = vim.fs.joinpath(directory, unpack(relative))
  return vim.fn.executable(python) == 1 and python or nil
end

---@class PythonEnvironment
---@field root string
---@field python string
---@field venv? string
---@field source string

---@param root? string
---@param opts? { quiet?: boolean }
---@return PythonEnvironment? environment
---@return string? error
function M.resolve(root, opts)
  root = M.canonical(root or M.root())
  if not require("core.workspace_security").is_trusted(root) then
    return nil, "Python is disabled in Workspace Safe Mode"
  end
  local venv, err = require("plugins.python.state").read(root)
  if type(venv) == "string" then
    local python = M.venv_python(venv)
    if python then return { root = root, python = python, venv = venv, source = "Selected venv" } end
    err = "Saved environment is unavailable: " .. venv .. "\nUsing inherited environment instead."
  end
  if err and not (opts and opts.quiet) and warned[root] ~= err then
    warned[root] = err
    notify("python_env_unavailable", err)
  end
  local python = vim.fn.exepath("python")
  if python == "" then python = vim.fn.exepath("python3") end
  if python == "" then return nil, "Python is not on PATH. Open Neovim from your Nix/direnv environment." end
  return { root = root, python = python, source = "Inherited environment" }
end

---@param environment PythonEnvironment
---@return table<string, string>? env Overrides for this child process only
function M.child_env(environment)
  if not environment.venv then return nil end
  return {
    VIRTUAL_ENV = environment.venv,
    PATH = require("plugins.lsp.path").prepend(vim.fs.dirname(environment.python), vim.env.PATH),
  }
end

---@param path string
---@return string
function M.workspace_for_path(path)
  return M.canonical(require("core.workspace_security").workspace_for_path(path, M.root()))
end

---Applied to each Basedpyright client configuration before it is initialized.
---@param _ table
---@param config vim.lsp.ClientConfig
function M.before_init(_, config)
  local root = M.workspace_for_path(config.root_dir or M.root())
  local environment = M.resolve(root)
  if environment then
    -- Native LSP has already captured this table in client.settings. Update it
    -- in place so the initialized client sends the selected interpreter.
    config.settings = config.settings or {}
    config.settings.python = vim.tbl_extend("force", config.settings.python or {}, { pythonPath = environment.python })
  end
end

local function refresh(root)
  local environment = M.resolve(root)
  if not environment then return end
  for _, client in ipairs(vim.lsp.get_clients({ name = "basedpyright" })) do
    if client.root_dir and M.workspace_for_path(client.root_dir) == root then
      client.settings =
        vim.tbl_deep_extend("force", client.settings or {}, { python = { pythonPath = environment.python } })
      client.config.settings = client.settings
      client:notify("workspace/didChangeConfiguration", { settings = client.settings })
    end
  end
end

---@param root string
---@param directory string|false false restores the inherited environment
---@return boolean changed
function M.choose(root, directory)
  root = M.canonical(root)
  if not require("core.workspace_security").is_trusted(root) then
    notify("python_task_blocked", "Python environment is disabled in Workspace Safe Mode")
    return false
  end
  if directory ~= false then
    directory = M.canonical(directory)
    if not M.venv_python(directory) then
      notify("python_env_invalid", directory)
      return false
    end
  end
  local saved, err = require("plugins.python.state").write(root, directory)
  if not saved then
    notify("python_env_save_failed", err)
    return false
  end
  warned[root] = nil
  refresh(root)
  local environment, resolve_error = M.resolve(root)
  vim.api.nvim_exec_autocmds("User", { pattern = "PythonEnvChanged", modeline = false, data = { root = root } })
  notify("python_env_selected", environment and (environment.source .. "\n" .. environment.python) or resolve_error)
  return true
end

---@param root? string
---@return {label: string, directory?: string|false, current?: boolean}[]
function M.candidates(root)
  root = M.canonical(root or M.root())
  if not require("core.workspace_security").is_trusted(root) then return {} end
  local environment = M.resolve(root)
  local current = environment and environment.venv
  local result = { { label = "Inherited environment (Nix/direnv/PATH)", directory = false, current = not current } }
  local seen = {}
  local function add(directory)
    directory = M.canonical(directory)
    if not seen[directory] and M.venv_python(directory) then
      seen[directory] = true
      result[#result + 1] = { label = directory, directory = directory, current = directory == current }
    end
  end
  for _, name in ipairs({ ".venv", "venv", "env" }) do
    add(vim.fs.joinpath(root, name))
  end
  if current then add(current) end
  result[#result + 1] = { label = "Choose directory…" }
  return result
end

function M.select()
  local root = M.root()
  if not require("core.workspace_security").require_trusted("Python environment") then return end
  vim.ui.select(M.candidates(root), {
    prompt = "Python environment",
    format_item = function(item) return (item.current and "● " or "  ") .. item.label end,
  }, function(item)
    if not item then return end
    if item.directory ~= nil then
      M.choose(root, item.directory)
    else
      vim.ui.input({ prompt = "Virtual environment directory: ", completion = "dir" }, function(directory)
        if directory and vim.trim(directory) ~= "" then
          directory = vim.fn.expand(directory)
          if vim.fn.isabsolutepath(directory) == 0 then directory = vim.fs.joinpath(root, directory) end
          M.choose(root, directory)
        end
      end)
    end
  end)
end

function M.reset() M.choose(M.root(), false) end

function M.info()
  local environment, err = M.resolve()
  notify(
    "python_env_info",
    environment and (environment.source .. "\n" .. environment.python .. "\n" .. environment.root) or err
  )
end

return M
