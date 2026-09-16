-- Central registry for every plugin declared through vim.pack.
--
-- Feature modules call M.add() at their existing loading boundary.  Keeping
-- the native specs here gives PackClean and tests one deterministic inventory
-- without loading every plugin during startup.

local M = {}

local function plain(name, src) return { name = name, src = src } end

local function ranged(name, src, range) return { name = name, src = src, range = range } end

local group_order = {
  "autopairs",
  "bufferline",
  "colorizer",
  "conform",
  "dap",
  "diffview",
  "fidget",
  "gitsigns",
  "kulala",
  "lsp",
  "lualine",
  "oil",
  "overseer",
  "render-markdown",
  "snacks",
  "spider",
  "surround",
  "theme",
  "treesitter",
  "treesitter-context",
  "which-key",
}

local groups = {
  autopairs = {
    plain("nvim-autopairs", "https://github.com/windwp/nvim-autopairs"),
  },
  bufferline = {
    plain("bufferline.nvim", "https://github.com/akinsho/bufferline.nvim"),
  },
  colorizer = {
    plain("nvim-colorizer.lua", "https://github.com/NvChad/nvim-colorizer.lua"),
  },
  conform = {
    plain("conform.nvim", "https://github.com/stevearc/conform.nvim"),
  },
  dap = {
    plain("nvim-dap", "https://github.com/mfussenegger/nvim-dap"),
    plain("nvim-dap-ui", "https://github.com/rcarriga/nvim-dap-ui"),
    plain("nvim-nio", "https://github.com/nvim-neotest/nvim-nio"),
    plain("nvim-dap-virtual-text", "https://github.com/theHamsta/nvim-dap-virtual-text"),
  },
  diffview = {
    plain("diffview.nvim", "https://github.com/sindrets/diffview.nvim"),
  },
  fidget = {
    plain("fidget.nvim", "https://github.com/j-hui/fidget.nvim"),
  },
  gitsigns = {
    plain("gitsigns.nvim", "https://github.com/lewis6991/gitsigns.nvim"),
  },
  kulala = {
    ranged("kulala.nvim", "https://github.com/mistweaverco/kulala.nvim", "6"),
  },
  lsp = {
    plain("nvim-lspconfig", "https://github.com/neovim/nvim-lspconfig"),
    ranged("blink.cmp", "https://github.com/Saghen/blink.cmp", "1"),
    plain("mason.nvim", "https://github.com/williamboman/mason.nvim"),
    plain("mason-lspconfig.nvim", "https://github.com/williamboman/mason-lspconfig.nvim"),
    plain("lazydev.nvim", "https://github.com/folke/lazydev.nvim"),
  },
  lualine = {
    plain("lualine.nvim", "https://github.com/nvim-lualine/lualine.nvim"),
  },
  oil = {
    plain("oil.nvim", "https://github.com/stevearc/oil.nvim"),
  },
  overseer = {
    plain("overseer.nvim", "https://github.com/stevearc/overseer.nvim"),
  },
  ["render-markdown"] = {
    plain("render-markdown.nvim", "https://github.com/MeanderingProgrammer/render-markdown.nvim"),
  },
  snacks = {
    plain("snacks.nvim", "https://github.com/folke/snacks.nvim"),
  },
  spider = {
    plain("nvim-spider", "https://github.com/chrisgrieser/nvim-spider"),
  },
  surround = {
    plain("nvim-surround", "https://github.com/kylechui/nvim-surround"),
  },
  theme = {
    plain("onedark.nvim", "https://github.com/navarasu/onedark.nvim"),
    plain("tokyonight.nvim", "https://github.com/folke/tokyonight.nvim"),
    plain("catppuccin", "https://github.com/catppuccin/nvim"),
    plain("kanagawa.nvim", "https://github.com/rebelot/kanagawa.nvim"),
    plain("vscode.nvim", "https://github.com/mofiqul/vscode.nvim"),
    plain("cendre", "https://github.com/Aejkatappaja/cendre"),
    plain("dark-2026", "https://github.com/code-2026-theme/nvim"),
    plain("kanagawa-paper.nvim", "https://github.com/thesimonho/kanagawa-paper.nvim"),
  },
  treesitter = {
    plain("nvim-treesitter", "https://github.com/nvim-treesitter/nvim-treesitter"),
    plain("nvim-treesitter-textobjects", "https://github.com/nvim-treesitter/nvim-treesitter-textobjects"),
  },
  ["treesitter-context"] = {
    plain("nvim-treesitter-context", "https://github.com/nvim-treesitter/nvim-treesitter-context"),
  },
  ["which-key"] = {
    plain("which-key.nvim", "https://github.com/folke/which-key.nvim"),
  },
}

local function source_name(src) return src:match("([^/]+)$"):gsub("%.git$", "") end

local owners = {}
local entries = {}
local seen_groups = {}
for _, group in ipairs(group_order) do
  if seen_groups[group] then error("duplicate plugin group: " .. group) end
  seen_groups[group] = true

  local group_entries = groups[group]
  if type(group_entries) ~= "table" then error("missing plugin group: " .. group) end
  for index, entry in ipairs(group_entries) do
    if
      type(entry.name) ~= "string"
      or not entry.name:match("^[%w_.-]+$")
      or entry.name == "."
      or entry.name == ".."
    then
      error(("invalid plugin name in group %s at index %d"):format(group, index))
    end
    if type(entry.src) ~= "string" or entry.src == "" then
      error(("invalid plugin source for %s in group %s"):format(entry.name, group))
    end
    if entry.range ~= nil and type(entry.range) ~= "string" then
      error(("invalid version range for %s"):format(entry.name))
    end
    if owners[entry.name] then
      error(("plugin %s has duplicate owners: %s and %s"):format(entry.name, owners[entry.name], group))
    end
    owners[entry.name] = group
    entries[#entries + 1] = { group = group, entry = entry }
  end
end
for group in pairs(groups) do
  if not seen_groups[group] then error("plugin group is not listed in group_order: " .. group) end
end

local function native_spec(entry)
  if entry.range or source_name(entry.src) ~= entry.name then
    return {
      src = entry.src,
      name = source_name(entry.src) ~= entry.name and entry.name or nil,
      version = entry.range and vim.version.range(entry.range) or nil,
    }
  end
  return entry.src
end

local function copy_spec(entry)
  local spec = native_spec(entry)
  return type(spec) == "table" and vim.deepcopy(spec) or spec
end

local function sorted_entries()
  local result = vim.deepcopy(entries)
  table.sort(result, function(left, right) return left.entry.name < right.entry.name end)
  return result
end

---@param group string
---@param opts? vim.pack.keyset.add
function M.add(group, opts)
  local group_entries = groups[group]
  if group_entries == nil then error("unknown plugin group: " .. tostring(group), 2) end

  local specs = {}
  for _, entry in ipairs(group_entries) do
    specs[#specs + 1] = copy_spec(entry)
  end
  vim.pack.add(specs, opts)
  return specs
end

function M.group_names() return vim.deepcopy(group_order) end

function M.declared_names()
  local names = {}
  for _, item in ipairs(sorted_entries()) do
    names[#names + 1] = item.entry.name
  end
  return names
end

function M.owners() return vim.deepcopy(owners) end

function M.specs()
  local specs = {}
  for _, item in ipairs(sorted_entries()) do
    local spec = native_spec(item.entry)
    specs[#specs + 1] = {
      group = item.group,
      name = item.entry.name,
      src = item.entry.src,
      version = type(spec) == "table" and spec.version or nil,
      spec = type(spec) == "table" and vim.deepcopy(spec) or spec,
    }
  end
  return specs
end

function M.clean_candidates(installed)
  if type(installed) ~= "table" then error("installed plugins must be a table", 2) end

  local declared = {}
  for _, name in ipairs(M.declared_names()) do
    declared[name] = true
  end

  local candidates = {}
  local seen = {}
  for _, plugin in ipairs(installed) do
    local name = plugin and plugin.spec and plugin.spec.name
    if type(name) == "string" and not declared[name] and not seen[name] then
      seen[name] = true
      candidates[#candidates + 1] = name
    end
  end
  table.sort(candidates)
  return candidates
end

return M
