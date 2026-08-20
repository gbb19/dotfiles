-- lua/languages/init.lua
-- Central language registry — auto-discovers all language modules in this directory.
-- To add a new language: create lua/languages/{lang}.lua with the standard contract.
-- No other files need to be modified.

---@class LanguageConfig
---@field opt_in? boolean
---@field lsp? { servers: string[], mason?: string[] }
---@field dap? { mason?: string[] }
---@field formatters? table<string, any>
---@field treesitter? string[]

---@class LanguageRegistry
---@field lsp_servers string[]   All LSP server names to enable
---@field mason_servers string[] Servers for Mason to auto-install
---@field dap_servers string[]   DAP servers to auto-install
---@field formatters table<string, any> conform-compatible formatters_by_ft
---@field treesitter_parsers string[] All Treesitter parser names to install
---@field required_treesitter_parsers string[] Editor-required parsers, independent of language targets
---@field formatter_owners table<string, string> Language owner for each formatter filetype

local M = {
  lsp_servers = {},
  mason_servers = {},
  dap_servers = {},
  formatters = {},
  treesitter_parsers = {},
  required_treesitter_parsers = { "regex" },
  formatter_owners = {},
}

local function append_values(target, values) vim.list_extend(target, values or {}) end

local utils = require("core.notify")
local lang_dir = vim.fn.stdpath("config") .. "/lua/languages"
local files = vim.fn.glob(lang_dir .. "/*.lua", false, true)
table.sort(files)

for _, filepath in ipairs(files) do
  local name = vim.fn.fnamemodify(filepath, ":t:r")
  if name ~= "init" then
    ---@type boolean, LanguageConfig|string
    local ok, config = pcall(require, "languages." .. name)
    if not ok then
      utils.notify("language_load_failed", name .. ": " .. tostring(config))
    elseif type(config) == "table" then
      if config.lsp then
        local is_opt_in = config.opt_in == true
        local project_servers = vim.g.project_lsp_servers or {}
        local should_enable = not is_opt_in

        if is_opt_in then
          for _, s in ipairs(config.lsp.servers or {}) do
            if vim.tbl_contains(project_servers, s) then
              should_enable = true
              break
            end
          end
        end

        if should_enable then vim.list_extend(M.lsp_servers, config.lsp.servers or {}) end
        vim.list_extend(M.mason_servers, config.lsp.mason or {})
      end
      if config.dap then vim.list_extend(M.dap_servers, config.dap.mason or {}) end
      if config.formatters then
        for filetype, formatter in pairs(config.formatters) do
          local owner = M.formatter_owners[filetype]
          if owner then error(("duplicate formatter ownership for %s: %s and %s"):format(filetype, owner, name)) end
          M.formatter_owners[filetype] = name
          M.formatters[filetype] = formatter
        end
      end
      if config.treesitter then append_values(M.treesitter_parsers, config.treesitter) end
    else
      utils.notify("language_invalid_module", name)
    end
  end
end

M.lsp_servers = vim.list.unique(M.lsp_servers)
M.mason_servers = vim.list.unique(M.mason_servers)
M.dap_servers = vim.list.unique(M.dap_servers)
M.required_treesitter_parsers = vim.list.unique(vim.deepcopy(M.required_treesitter_parsers))
M.treesitter_parsers =
  vim.list.unique(vim.list_extend(vim.deepcopy(M.required_treesitter_parsers), M.treesitter_parsers))

---@param targets string[]
---@return {servers: string[], daps: string[], parsers: string[]}|nil, string|nil, any
function M.targeted(targets)
  local result = { servers = {}, daps = {}, parsers = {} }
  for _, target in ipairs(targets) do
    local ok, config = pcall(require, "languages." .. target)
    if not ok or type(config) ~= "table" then return nil, target, config end
    if config.lsp and config.lsp.mason then append_values(result.servers, config.lsp.mason) end
    if config.dap and config.dap.mason then append_values(result.daps, config.dap.mason) end
    if config.treesitter then append_values(result.parsers, config.treesitter) end
  end
  result.servers = vim.list.unique(result.servers)
  result.daps = vim.list.unique(result.daps)
  result.parsers = vim.list.unique(result.parsers)
  return result
end

return M
