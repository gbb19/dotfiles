-- lua/plugins/hurl/buffers.lua
-- Buffer-local mappings and navigation for Hurl request documents.

local M = {}

---Jump to next or previous HTTP request entry.
---@param bufnr integer
---@param direction integer 1 for next, -1 for prev
local function jump_entry(bufnr, direction)
  local win = vim.api.nvim_get_current_win()
  local cursor_line = vim.api.nvim_win_get_cursor(win)[1]
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)

  local HTTP_METHODS = {
    GET = true, POST = true, PUT = true, DELETE = true,
    PATCH = true, HEAD = true, OPTIONS = true,
  }

  local target_line = nil
  if direction > 0 then
    for idx = cursor_line + 1, #lines do
      local method = lines[idx]:match("^%s*([A-Z]+)%s+https?://") or lines[idx]:match("^%s*([A-Z]+)%s+{{")
      if method and HTTP_METHODS[method] then
        target_line = idx
        break
      end
    end
  else
    for idx = cursor_line - 1, 1, -1 do
      local method = lines[idx]:match("^%s*([A-Z]+)%s+https?://") or lines[idx]:match("^%s*([A-Z]+)%s+{{")
      if method and HTTP_METHODS[method] then
        target_line = idx
        break
      end
    end
  end

  if target_line then
    vim.api.nvim_win_set_cursor(win, { target_line, 0 })
  end
end

---Setup buffer-local keymaps for a Hurl document.
---@param bufnr integer
function M.setup_buffer(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(bufnr) then return end
  if vim.b[bufnr].hurl_configured then return end
  vim.b[bufnr].hurl_configured = true

  local opts = { buf = bufnr, silent = true }
  local runner = require("plugins.hurl.runner")
  local env = require("plugins.hurl.environment")
  local results = require("plugins.hurl.results")

  -- Execution keymaps under <leader>h
  vim.keymap.set({ "n", "v" }, "<leader>hr", function() runner.run_entry(bufnr) end, vim.tbl_extend("force", opts, { desc = "Hurl: Run Current Entry" }))
  vim.keymap.set({ "n", "v" }, "<leader>ha", function() runner.run_file(bufnr) end, vim.tbl_extend("force", opts, { desc = "Hurl: Run All Entries" }))
  vim.keymap.set("n", "<leader>ht", function() runner.run_test(bufnr) end, vim.tbl_extend("force", opts, { desc = "Hurl: Run in Test Mode" }))
  vim.keymap.set("n", "<leader>he", function() env.select(bufnr) end, vim.tbl_extend("force", opts, { desc = "Hurl: Select Environment" }))
  vim.keymap.set("n", "<leader>hc", function() runner.copy_curl(bufnr) end, vim.tbl_extend("force", opts, { desc = "Hurl: Copy as cURL" }))
  vim.keymap.set("n", "<leader>ho", function() results.open_latest(bufnr) end, vim.tbl_extend("force", opts, { desc = "Hurl: Open Latest Result" }))
  vim.keymap.set("n", "<leader>hh", function() results.select_history(bufnr) end, vim.tbl_extend("force", opts, { desc = "Hurl: Result History" }))
  vim.keymap.set("n", "<leader>hx", function() results.clear_results(bufnr) end, vim.tbl_extend("force", opts, { desc = "Hurl: Clear Buffer Results" }))
  vim.keymap.set("n", "<leader>hC", function() runner.cancel(bufnr) end, vim.tbl_extend("force", opts, { desc = "Hurl: Cancel Execution" }))
  vim.keymap.set("n", "<leader>hg", function() require("plugins.hurl.graphql").interactive_download(bufnr) end, vim.tbl_extend("force", opts, { desc = "Hurl: Download GraphQL Schema" }))
  vim.keymap.set("n", "<leader>hs", function() require("plugins.hurl.graphql.picker").open(bufnr) end, vim.tbl_extend("force", opts, { desc = "Hurl: Search GraphQL Operations" }))
  vim.keymap.set("n", "<leader>hp", function() env.toggle_secrets() end, vim.tbl_extend("force", opts, { desc = "Hurl: Toggle Secrets Masking" }))

  -- Hover documentation on K
  vim.keymap.set("n", "K", function() require("plugins.hurl.hover").show_hover(bufnr) end, vim.tbl_extend("force", opts, { desc = "Hurl: Hover Documentation" }))

  -- Navigation between request entries
  vim.keymap.set("n", "]r", function() jump_entry(bufnr, 1) end, vim.tbl_extend("force", opts, { desc = "Hurl: Next Request Entry" }))
  vim.keymap.set("n", "[r", function() jump_entry(bufnr, -1) end, vim.tbl_extend("force", opts, { desc = "Hurl: Previous Request Entry" }))
end

function M.setup()
  -- User commands
  vim.api.nvim_create_user_command("HurlHover", function() require("plugins.hurl.hover").show_hover() end, { desc = "Show Hurl / GraphQL hover documentation" })
  vim.api.nvim_create_user_command("HurlRun", function() require("plugins.hurl.runner").run_entry() end, { desc = "Run Hurl entry under cursor" })
  vim.api.nvim_create_user_command("HurlRunAll", function() require("plugins.hurl.runner").run_file() end, { desc = "Run all Hurl entries in buffer" })
  vim.api.nvim_create_user_command("HurlTest", function() require("plugins.hurl.runner").run_test() end, { desc = "Run Hurl in test mode" })
  vim.api.nvim_create_user_command("HurlEnv", function() require("plugins.hurl.environment").select() end, { desc = "Select Hurl environment" })
  vim.api.nvim_create_user_command("HurlCurl", function() require("plugins.hurl.runner").copy_curl() end, { desc = "Export Hurl request as cURL" })
  vim.api.nvim_create_user_command("HurlToggleSecrets", function() require("plugins.hurl.environment").toggle_secrets() end, { desc = "Toggle masking of Hurl secret variables" })
  vim.api.nvim_create_user_command("HurlGraphQLDownload", function(opts) require("plugins.hurl.graphql").interactive_download(nil, opts.args ~= "" and opts.args or nil) end, { nargs = "?", desc = "Download GraphQL Schema" })
  vim.api.nvim_create_user_command("HurlGraphQLSearch", function() require("plugins.hurl.graphql.picker").open() end, { desc = "Search and insert GraphQL operations" })

  local group = vim.api.nvim_create_augroup("HurlConfigBuffers", { clear = true })
  vim.api.nvim_create_autocmd("FileType", {
    group = group,
    pattern = "hurl",
    callback = function(args) M.setup_buffer(args.buf) end,
  })

  if vim.bo.filetype == "hurl" then
    M.setup_buffer(vim.api.nvim_get_current_buf())
  end
end

return M
