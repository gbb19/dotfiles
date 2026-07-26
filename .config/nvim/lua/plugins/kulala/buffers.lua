-- Buffer-local Kulala mappings for HTTP request documents.

local M = {}

local function call(method, needs_environment)
  return function()
    local bufnr = vim.api.nvim_get_current_buf()
    local invoke = function()
      require("kulala")[method]()
    end
    if needs_environment then
      require("plugins.kulala.environment").with_active(bufnr, invoke)
    else
      invoke()
    end
  end
end

---@param bufnr integer
function M.setup_buffer(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(bufnr) or vim.b[bufnr].kulala_configured then return end
  if vim.b[bufnr].kulala_synthetic or vim.api.nvim_buf_get_name(bufnr):match("^kulala://") then return end

  vim.b[bufnr].kulala_configured = true
  local opts = { buffer = bufnr, silent = true }
  local function map(mode, lhs, method, desc, needs_environment)
    vim.keymap.set(mode, lhs, call(method, needs_environment), vim.tbl_extend("force", opts, {
      desc = "Kulala: " .. desc,
    }))
  end

  map({ "n", "v" }, "<leader>kr", "run", "Run Current Request", true)
  map({ "n", "v" }, "<leader>ka", "run_all", "Run All Requests", true)
  map("n", "<leader>kl", "replay", "Replay Last Request", true)
  map("n", "<leader>kf", "search", "Find Named Request")
  vim.keymap.set("n", "<leader>ke", function()
    require("plugins.kulala.environment").select(bufnr)
  end, vim.tbl_extend("force", opts, {
    desc = "Kulala: Select Environment",
  }))
  map("n", "<leader>kg", "download_graphql_schema", "Download GraphQL Schema", true)
  vim.keymap.set("n", "<leader>ks", function()
    local source_buf = vim.api.nvim_get_current_buf()
    require("plugins.kulala.environment").with_active(source_buf, function()
      require("plugins.kulala.schema").open()
    end)
  end, vim.tbl_extend("force", opts, {
    desc = "Kulala: Search GraphQL Schema",
  }))
  vim.keymap.set("n", "<leader>ki", function()
    local source_buf = vim.api.nvim_get_current_buf()
    require("plugins.kulala.environment").with_active(source_buf, function()
      require("plugins.kulala.inspect").toggle()
    end)
  end, vim.tbl_extend("force", opts, {
    desc = "Kulala: Inspect Resolved Request",
  }))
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
  vim.keymap.set("n", "<leader>kx", function()
    require("plugins.kulala.examples").run_and_save(bufnr)
  end, vim.tbl_extend("force", opts, {
    desc = "Kulala: Run and Save Example",
  }))
  vim.keymap.set("n", "<leader>kv", function()
    require("plugins.kulala.examples").browse(bufnr)
  end, vim.tbl_extend("force", opts, {
    desc = "Kulala: View Examples",
  }))
  map("n", "<leader>kc", "copy", "Copy Request as cURL", true)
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
