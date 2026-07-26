local M = {}

local upstream = require("plugins.kulala.upstream")

local PROJECT_ENVIRONMENTS = "KulalaProjectEnvironments"
local states = {}

local function normalize(path)
  if not path or path == "" then
    return nil
  end
  return vim.fs.normalize(vim.fn.fnamemodify(path, ":p"))
end

local function source_path(bufnr)
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then
    return nil
  end
  local name = vim.api.nvim_buf_get_name(bufnr)
  if name == "" then
    return nil
  end
  return normalize(name)
end

local function is_request_buffer(bufnr)
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then return false end
  if vim.b[bufnr].kulala_synthetic then return false end
  local filetype = vim.bo[bufnr].filetype
  if filetype ~= "http" and filetype ~= "rest" then return false end
  return not vim.api.nvim_buf_get_name(bufnr):match("^kulala://")
end

local function project_key(bufnr)
  local path = source_path(bufnr)
  if not path then
    return nil
  end

  local directory = vim.fs.dirname(path)
  local environment_file = vim.fs.find({
    "http-client.env.json",
    "http-client.private.env.json",
    "kuba.yaml",
  }, {
    path = directory,
    upward = true,
    type = "file",
    limit = 1,
  })[1]

  if environment_file then
    return normalize(vim.fs.dirname(environment_file))
  end

  return normalize(vim.fs.root(directory, ".git") or directory)
end

local function persisted()
  local environments = vim.g[PROJECT_ENVIRONMENTS]
  return type(environments) == "table" and environments or {}
end

local function persist(project, environment)
  if not project then
    return
  end
  local environments = persisted()
  environments[project] = environment
  vim.g[PROJECT_ENVIRONMENTS] = environments
end

local function state_for(bufnr)
  local key = project_key(bufnr)
  local state = states[bufnr]
  if not state or state.project_key ~= key then
    state = {
      catalog = {},
      environment = nil,
      loaded = false,
      loading = false,
      project_key = key,
      waiters = {},
    }
    states[bufnr] = state
  end
  return state
end

local function environment_names(catalog)
  local names = {}
  for name, value in pairs(catalog or {}) do
    if type(name) == "string" and name:sub(1, 1) ~= "$" and type(value) == "table" then
      names[#names + 1] = name
    end
  end
  table.sort(names)
  return names
end

local function real_environment(catalog, name)
  return type(name) == "string" and name ~= "" and type(catalog[name]) == "table"
end

local function choose(catalog, preferred, default)
  if real_environment(catalog, preferred) then
    return preferred
  end
  if real_environment(catalog, default) then
    return default
  end

  local production
  for _, name in ipairs(environment_names(catalog)) do
    if name:lower():find("prod", 1, true) then
      production = production or name
    else
      return name
    end
  end
  return production
end

local function refresh_statusline()
  pcall(vim.cmd, "redrawstatus")
end

local function refresh_inlay_hints(bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) then return end
  local has_kulala_lsp = false
  for _, client in ipairs(vim.lsp.get_clients({ bufnr = bufnr })) do
    if client.name == "kulala-core-lsp" then has_kulala_lsp = true break end
  end
  if not has_kulala_lsp then return end
  vim.lsp.inlay_hint.enable(false, { bufnr = bufnr })
  vim.schedule(function()
    if vim.api.nvim_buf_is_valid(bufnr) then vim.lsp.inlay_hint.enable(true, { bufnr = bufnr }) end
  end)
end

local function activate(bufnr, state)
  if bufnr ~= vim.api.nvim_get_current_buf() then
    return
  end

  if state.environment then
    upstream.select_environment(state.environment)
  else
    upstream.clear_environment()
  end
  vim.b[bufnr].kulala_selected_env = state.environment
  refresh_statusline()
end

local function drain_waiters(bufnr, state)
  local waiters = state.waiters
  state.waiters = {}
  for _, callback in ipairs(waiters) do
    callback(state.environment, bufnr)
  end
end

local function apply_catalog(bufnr, state, catalog)
  if not vim.api.nvim_buf_is_valid(bufnr) or states[bufnr] ~= state then
    return
  end

  state.catalog = type(catalog) == "table" and catalog or {}
  state.loaded = true
  state.loading = false

  local saved = state.project_key and persisted()[state.project_key] or nil
  local default = upstream.config().default_env
  state.environment = choose(state.catalog, saved or state.environment, default)

  if state.project_key then
    persist(state.project_key, state.environment)
  end

  activate(bufnr, state)
  drain_waiters(bufnr, state)
end

function M.refresh(bufnr, force, callback)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if not is_request_buffer(bufnr) then
    if callback then callback(nil, bufnr) end
    return
  end

  local state = state_for(bufnr)
  if callback then
    table.insert(state.waiters, callback)
  end

  if state.loaded and not force then
    activate(bufnr, state)
    drain_waiters(bufnr, state)
    return
  end
  if state.loading then
    return
  end

  state.loading = true
  upstream.refresh_environment_catalog(bufnr, force, function(catalog)
    vim.schedule(function()
      apply_catalog(bufnr, state, catalog)
    end)
  end)
end

function M.get(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if not is_request_buffer(bufnr) then
    return nil
  end

  local state = state_for(bufnr)
  if real_environment(state.catalog, state.environment) then
    return state.environment
  end
  return nil
end

function M.project_root(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  return project_key(bufnr)
end

function M.activate(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end
  activate(bufnr, state_for(bufnr))
end

function M.set(bufnr, environment)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return false
  end
  local state = state_for(bufnr)
  if not real_environment(state.catalog, environment) then
    return false
  end
  if state.project_key then
    persist(state.project_key, environment)
    for candidate_buf, candidate in pairs(states) do
      if candidate.project_key == state.project_key and real_environment(candidate.catalog, environment) then
        candidate.environment = environment
        if vim.api.nvim_buf_is_valid(candidate_buf) then
          vim.b[candidate_buf].kulala_selected_env = environment
          refresh_inlay_hints(candidate_buf)
        end
      end
    end
  else
    state.environment = environment
  end
  activate(bufnr, state)
  refresh_inlay_hints(bufnr)
  return true
end

function M.with_active(bufnr, callback)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  M.refresh(bufnr, false, function()
    if not vim.api.nvim_buf_is_valid(bufnr) then
      return
    end
    local previous_buf = vim.api.nvim_get_current_buf()
    vim.api.nvim_buf_call(bufnr, function()
      activate(bufnr, state_for(bufnr))
      callback()
    end)
    if
      previous_buf ~= bufnr
      and vim.api.nvim_buf_is_valid(previous_buf)
      and vim.api.nvim_get_current_buf() == previous_buf
    then
      activate(previous_buf, state_for(previous_buf))
    end
  end)
end

function M.select(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  M.refresh(bufnr, false, function(_, source_buf)
    local state = state_for(source_buf)
    local names = environment_names(state.catalog)
    if vim.tbl_isempty(names) then
      require("core.notify").notify("kulala_env_none")
      return
    end

    vim.ui.select(names, {
      prompt = "Kulala environment",
      format_item = function(name)
        return name == state.environment and (name .. " (active)") or name
      end,
    }, function(choice)
      if not choice or not vim.api.nvim_buf_is_valid(source_buf) then
        return
      end
      M.set(source_buf, choice)
    end)
  end)
end

function M.setup()
  local group = vim.api.nvim_create_augroup("KulalaEnvironment", { clear = true })

  vim.api.nvim_create_autocmd({ "BufEnter", "FileType" }, {
    group = group,
    callback = function(args)
      if is_request_buffer(args.buf) then
        M.refresh(args.buf, false)
      end
    end,
  })

  vim.api.nvim_create_autocmd("BufWritePost", {
    group = group,
    pattern = { "http-client.env.json", "http-client.private.env.json", "kuba.yaml" },
    callback = function()
      upstream.invalidate_environment_catalog()
      for bufnr, state in pairs(states) do
        if
          is_request_buffer(bufnr)
        then
          state.loaded = false
          M.refresh(bufnr, true)
        end
      end
    end,
  })

  vim.api.nvim_create_autocmd("BufWipeout", {
    group = group,
    callback = function(args)
      states[args.buf] = nil
    end,
  })

  local current = vim.api.nvim_get_current_buf()
  if is_request_buffer(current) then
    M.refresh(current, false)
  end
end

M._test = {
  choose = choose,
  is_request_buffer = is_request_buffer,
  project_key = project_key,
  states = states,
}

return M
