-- GraphQL navigation with one argv-based asynchronous search implementation.

local search = require("core.graphql_search")
local bufnr = vim.api.nvim_get_current_buf()
local opts = { buffer = bufnr, silent = true }

local function lsp_fallback(method)
  local ok = pcall(function() vim.lsp.buf[method]() end)
  return ok
end

local function run_search(pattern, search_opts, title, fallback)
  search_opts = vim.tbl_extend("force", { bufnr = bufnr }, search_opts or {})
  search.search(search_opts, function(items, error)
    if error then
      if fallback then fallback() else lsp_fallback("references") end
      return
    end
    if not items or #items == 0 then
      if fallback then fallback() end
      return
    end
    search.quickfix(items, title)
  end)
end

vim.keymap.set("n", "gd", function()
  local cword = vim.fn.expand("<cword>")
  if cword == "" then return end
  run_search(
    search.definition_pattern(cword),
    { glob = "*.graphql" },
    "GraphQL Definition: " .. cword,
    function() lsp_fallback("definition") end
  )
end, vim.tbl_extend("force", opts, { desc = "Go to GraphQL Definition" }))

vim.keymap.set("n", "gr", function()
  local cword = vim.fn.expand("<cword>")
  if cword == "" then return end
  run_search(
    search.reference_pattern(cword),
    { literal = true, word = true, glob = "*.graphql" },
    "GraphQL References: " .. cword,
    function() lsp_fallback("references") end
  )
end, vim.tbl_extend("force", opts, { desc = "Find GraphQL References" }))

vim.keymap.set("n", "K", function()
  local cword = vim.fn.expand("<cword>")
  if cword == "" then return end
  local source_cursor = vim.api.nvim_win_get_cursor(0)
  search.search({
    bufnr = bufnr,
    pattern = search.definition_pattern(cword),
    glob = "*.graphql",
  }, function(items, error)
    if not vim.api.nvim_buf_is_valid(bufnr)
      or vim.api.nvim_get_current_buf() ~= bufnr
      or not vim.deep_equal(vim.api.nvim_win_get_cursor(0), source_cursor)
    then
      return
    end
    if error or not items or not items[1] then
      pcall(function() vim.lsp.buf.hover({ border = "rounded" }) end)
      return
    end
    local item = items[1]
    search.read_file_async(item.filename, function(content)
      if not vim.api.nvim_buf_is_valid(bufnr)
        or vim.api.nvim_get_current_buf() ~= bufnr
        or not vim.deep_equal(vim.api.nvim_win_get_cursor(0), source_cursor)
      then
        return
      end
      if not content then
        pcall(function() vim.lsp.buf.hover({ border = "rounded" }) end)
        return
      end
      local lines = search.extract_block(content, item.lnum)
      if #lines == 0 then
        pcall(function() vim.lsp.buf.hover({ border = "rounded" }) end)
        return
      end
      vim.lsp.util.open_floating_preview(lines, "graphql", { border = "rounded" })
    end)
  end)
end, vim.tbl_extend("force", opts, { desc = "GraphQL Hover Definition" }))
