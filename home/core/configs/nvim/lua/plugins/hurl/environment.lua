-- lua/plugins/hurl/environment.lua
-- Project-scoped environment variable discovery, selection, and persistence for Hurl.

local M = {}

local PROJECT_ENVIRONMENTS = "HurlProjectEnvironments"
local states = {}

local function normalize(path)
  if not path or path == "" then return nil end
  return vim.fs.normalize(vim.fn.fnamemodify(path, ":p"))
end

local function source_path(bufnr)
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then return nil end
  local name = vim.api.nvim_buf_get_name(bufnr)
  if name == "" then return nil end
  return normalize(name)
end

---@param bufnr? integer
---@return string
function M.project_root(bufnr)
  local path = source_path(bufnr or vim.api.nvim_get_current_buf())
  if not path then return normalize(vim.fn.getcwd()) or "." end
  local directory = vim.fs.dirname(path)
  local git_root = vim.fs.root(directory, ".git")
  if git_root then return normalize(git_root) end
  return normalize(directory)
end

local function persisted()
  local envs = vim.g[PROJECT_ENVIRONMENTS]
  return type(envs) == "table" and envs or {}
end

local function persist(project, env)
  if not project then return end
  local envs = persisted()
  envs[project] = env
  vim.g[PROJECT_ENVIRONMENTS] = envs
end

---Discover environment files in project root and subdirectories.
---@param root string
---@return table<string, string> mapping of env_name -> file_path
function M.discover_envs(root)
  local env_map = {}
  local candidates = vim.fs.find(function(name)
    return name:match("^%.env") or name:match("%.env$") or name == "vars.env" or name:match("%.properties$")
  end, {
    path = root,
    type = "file",
    limit = 20,
  })

  for _, path in ipairs(candidates) do
    local fname = vim.fs.basename(path)
    local name = fname:match("^%.env%.(.*)$") or fname:match("^(.*)%.env$") or fname:match("^(.*)%.properties$")
    if not name or name == "" then
      name = fname == ".env" and "default" or fname
    end
    -- Normalize name (e.g. .env.local -> local)
    name = name:gsub("^%.", "")
    if not env_map[name] then
      env_map[name] = normalize(path)
    end
  end

  return env_map
end

---@param bufnr? integer
---@return string|nil env_name
function M.get(bufnr)
  local root = M.project_root(bufnr)
  local active = persisted()[root]
  if active and active ~= "" then return active end

  -- Fallback to discovering available environments
  local env_map = M.discover_envs(root)
  local names = vim.tbl_keys(env_map)
  table.sort(names)

  -- Preferred default names
  for _, candidate in ipairs({ "local", "dev", "development", "default" }) do
    if env_map[candidate] then
      persist(root, candidate)
      return candidate
    end
  end

  if #names > 0 then
    -- Avoid prod by default
    for _, name in ipairs(names) do
      if not name:lower():find("prod", 1, true) then
        persist(root, name)
        return name
      end
    end
    persist(root, names[1])
    return names[1]
  end

  return nil
end

---@param bufnr? integer
---@param env_name string
function M.set(bufnr, env_name)
  local root = M.project_root(bufnr)
  persist(root, env_name)
end

---Return CLI flags for the active environment.
---@param bufnr? integer
---@return string[] flags
function M.flags(bufnr)
  local root = M.project_root(bufnr)
  local active = M.get(bufnr)
  if not active then return {} end

  local env_map = M.discover_envs(root)
  local file = env_map[active]
  if file and vim.fn.filereadable(file) == 1 then
    return { "--variables-file", file }
  end

  return {}
end

---Interactive environment picker.
---@param bufnr? integer
---@param on_select? fun(selected: string)
function M.select(bufnr, on_select)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local root = M.project_root(bufnr)
  local env_map = M.discover_envs(root)
  local names = vim.tbl_keys(env_map)
  table.sort(names)

  if #names == 0 then
    require("core.notify").notify("hurl_env_none", "Create a .env or .env.<name> file in " .. root, {
      title = "Hurl Environment",
    })
    return
  end

  local current = M.get(bufnr)
  vim.ui.select(names, {
    prompt = "Select Hurl Environment:",
    format_item = function(item)
      local path = env_map[item] or ""
      local relative = vim.fn.fnamemodify(path, ":.")
      local marker = item == current and " (active)" or ""
      return ("%-15s [%s]%s"):format(item, relative, marker)
    end,
  }, function(choice)
    if choice then
      M.set(bufnr, choice)
      vim.cmd("redrawstatus")
      require("core.notify").notify(
        "hurl_result_active",
        ("Switched environment to '%s'"):format(choice),
        { title = "Hurl Environment" }
      )
      if on_select then on_select(choice) end
    end
  end)
end

return M
