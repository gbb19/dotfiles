-- Validate Kulala's persisted environment against the current project catalog.

local M = {}

---@class KulalaEnvironmentState
---@field catalog table
---@field environment string|nil
---@field loaded boolean
---@field loading boolean

---@type table<integer, KulalaEnvironmentState>
local states = {}

local function state_for(bufnr)
  states[bufnr] = states[bufnr] or {
    catalog = {},
    environment = nil,
    loaded = false,
    loading = false,
  }
  return states[bufnr]
end

local function choose(catalog, selected, default_env)
  if type(selected) == "string" and selected ~= "" and type(catalog[selected]) == "table" then
    return selected
  end
  if type(default_env) == "string" and default_env ~= "" and type(catalog[default_env]) == "table" then
    return default_env
  end

  local names = {}
  for name, value in pairs(catalog) do
    if name ~= "$kulalaShared" and type(value) == "table" then names[#names + 1] = name end
  end
  table.sort(names)
  for _, name in ipairs(names) do
    if not name:lower():find("prod", 1, true) then return name end
  end
  return names[1]
end

local function apply_selection(bufnr, catalog)
  local state = state_for(bufnr)
  state.catalog = type(catalog) == "table" and catalog or {}
  state.loaded = true
  state.loading = false

  local ok, kulala = pcall(require, "kulala")
  if not ok then return end
  local selected = type(kulala.get_selected_env) == "function" and kulala.get_selected_env() or nil
  local config_ok, config = pcall(function() return require("kulala.config").get() end)
  local default_env = config_ok and config.default_env or nil
  local environment = choose(state.catalog, selected, default_env)
  state.environment = environment

  if vim.api.nvim_buf_is_valid(bufnr) then vim.b[bufnr].kulala_validated_env = environment end
  if vim.api.nvim_get_current_buf() == bufnr then
    if environment and environment ~= selected and type(kulala.set_selected_env) == "function" then
      kulala.set_selected_env(environment)
    elseif not environment then
      vim.g.kulala_selected_env = nil
      pcall(function() require("kulala.db").update().selected_env = nil end)
    end
  end

  pcall(function() require("lualine").refresh({ place = { "statusline" } }) end)
end

---@param bufnr? integer
---@param force? boolean
function M.refresh(bufnr, force)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(bufnr) then return end
  local filetype = vim.bo[bufnr].filetype
  if filetype ~= "http" and filetype ~= "rest" then return end

  local state = state_for(bufnr)
  if state.loading then return end
  state.loading = true

  local ok, manager = pcall(require, "kulala.ui.env_manager")
  if not ok or type(manager.refresh_async) ~= "function" then
    state.loading = false
    return
  end

  vim.api.nvim_buf_call(bufnr, function()
    manager.refresh_async(force == true, function(catalog)
      vim.schedule(function()
        if vim.api.nvim_buf_is_valid(bufnr) then apply_selection(bufnr, catalog) end
      end)
    end)
  end)
end

---@param bufnr? integer
---@return string|nil
function M.get(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(bufnr) then return nil end
  local state = state_for(bufnr)
  if not state.loaded then
    M.refresh(bufnr, false)
    return nil
  end

  local ok, kulala = pcall(require, "kulala")
  local selected = ok and type(kulala.get_selected_env) == "function" and kulala.get_selected_env() or nil
  local config_ok, config = pcall(function() return require("kulala.config").get() end)
  local environment = choose(state.catalog, selected, config_ok and config.default_env or nil)
  state.environment = environment
  return environment
end

function M.setup()
  local group = vim.api.nvim_create_augroup("KulalaEnvironmentValidation", { clear = true })
  vim.api.nvim_create_autocmd({ "BufEnter", "FileType" }, {
    group = group,
    pattern = "*",
    callback = function(args)
      local filetype = vim.api.nvim_buf_is_valid(args.buf) and vim.bo[args.buf].filetype or ""
      if filetype == "http" or filetype == "rest" then M.refresh(args.buf, false) end
    end,
  })
  vim.api.nvim_create_autocmd("BufWritePost", {
    group = group,
    pattern = {
      "http-client.env.json",
      "http-client.private.env.json",
      "kuba.yaml",
    },
    callback = function()
      local ok, manager = pcall(require, "kulala.ui.env_manager")
      if ok and type(manager.invalidate_cache) == "function" then manager.invalidate_cache() end
      for bufnr, _ in pairs(states) do
        if vim.api.nvim_buf_is_valid(bufnr) then
          states[bufnr].loaded = false
          M.refresh(bufnr, true)
        else
          states[bufnr] = nil
        end
      end
    end,
  })

  local bufnr = vim.api.nvim_get_current_buf()
  if vim.bo[bufnr].filetype == "http" or vim.bo[bufnr].filetype == "rest" then M.refresh(bufnr, false) end
end

M._test = {
  choose = choose,
  states = states,
}

return M
