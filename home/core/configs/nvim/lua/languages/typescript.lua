local project = require("core.project")

local oxfmt_config_files = {
  ".oxfmtrc.json",
  ".oxfmtrc.jsonc",
  "oxfmt.config.ts",
  "oxfmt.config.mts",
}

---Select Oxfmt only when an Oxfmt config is present in the file's ancestry.
---Project formatter overrides are resolved first, including for unnamed buffers.
local function get_formatter(bufnr)
  local bufname = vim.api.nvim_buf_get_name(bufnr)
  local function default_check()
    if bufname == "" then return { "prettierd", "prettier", stop_after_first = true } end

    local root = vim.fs.find(oxfmt_config_files, { upward = true, path = vim.fs.dirname(bufname) })[1]

    if root then return { "oxfmt" } end

    return { "prettierd", "prettier", stop_after_first = true }
  end

  return project.get_formatter(vim.bo[bufnr].filetype, default_check)
end

---@type LanguageConfig
return {
  lsp = {
    servers = { "tsc", "vtsls", "eslint", "oxlint" },
    -- eslint: managed by Mason (Neovim-specific tooling)
    -- Prettier/prettierd: intentionally excluded — use project-local node_modules/.bin instead
    mason = { "tsc", "vtsls", "eslint", "oxlint" },
  },
  dap = {
    mason = { "js-debug-adapter" },
  },
  formatters = {
    javascript = get_formatter,
    typescript = get_formatter,
    javascriptreact = get_formatter,
    typescriptreact = get_formatter,
  },
  treesitter = { "typescript", "tsx", "javascript" },
}
