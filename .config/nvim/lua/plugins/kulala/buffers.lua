-- Buffer-local Kulala mappings for HTTP request documents.

local M = {}

local function call(method)
  return function()
    require("kulala")[method]()
  end
end

---@param bufnr integer
function M.setup_buffer(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(bufnr) or vim.b[bufnr].kulala_configured then return end

  vim.b[bufnr].kulala_configured = true
  local opts = { buffer = bufnr, silent = true }
  local function map(mode, lhs, method, desc)
    vim.keymap.set(mode, lhs, call(method), vim.tbl_extend("force", opts, {
      desc = "Kulala: " .. desc,
    }))
  end

  map({ "n", "v" }, "<leader>kr", "run", "Run Current Request")
  map({ "n", "v" }, "<leader>ka", "run_all", "Run All Requests")
  map("n", "<leader>kl", "replay", "Replay Last Request")
  map("n", "<leader>kf", "search", "Find Named Request")
  map("n", "<leader>ke", "set_selected_env", "Select Environment")
  map("n", "<leader>kg", "download_graphql_schema", "Download GraphQL Schema")
  vim.keymap.set("n", "<leader>ks", function()
    require("plugins.kulala.schema").open()
  end, vim.tbl_extend("force", opts, {
    desc = "Kulala: Search GraphQL Schema",
  }))
  map("n", "<leader>ki", "inspect", "Inspect Resolved Request")
  vim.keymap.set("n", "<leader>ko", function()
    require("plugins.kulala.results").open_latest()
  end, vim.tbl_extend("force", opts, {
    desc = "Kulala: Open Latest Result",
  }))
  vim.keymap.set("n", "<leader>kh", function()
    require("plugins.kulala.results").select_history()
  end, vim.tbl_extend("force", opts, {
    desc = "Kulala: Result History",
  }))
  map("n", "<leader>kc", "copy", "Copy Request as cURL")
  map("n", "<leader>kn", "jump_next", "Next Request")
  map("n", "<leader>kp", "jump_prev", "Previous Request")
end

function M.setup()
  local group = vim.api.nvim_create_augroup("KulalaConfigBuffers", { clear = true })
  vim.api.nvim_create_autocmd("FileType", {
    group = group,
    pattern = { "http", "rest" },
    callback = function(args)
      M.setup_buffer(args.buf)
    end,
  })

  if vim.bo.filetype == "http" or vim.bo.filetype == "rest" then
    M.setup_buffer(vim.api.nvim_get_current_buf())
  end
end

return M
