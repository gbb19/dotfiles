-- GraphQL navigation with one argv-based asynchronous search implementation.

local search = require("core.graphql_search")
local notify = require("core.notify")
local bufnr = vim.api.nvim_get_current_buf()
local opts = { buffer = bufnr, silent = true }

local lsp_method_map = {
  definition = "textDocument/definition",
  references = "textDocument/references",
  hover = "textDocument/hover",
}

local function lsp_supports(method)
  local lsp_method = lsp_method_map[method] or method
  local clients = vim.lsp.get_clients({ bufnr = bufnr })
  for _, client in ipairs(clients) do
    if client.supports_method(lsp_method, bufnr) then
      return true
    end
  end
  return false
end

local snacks_picker_map = {
  definition = "lsp_definitions",
  references = "lsp_references",
}

local function lsp_fallback(method)
  if not lsp_supports(method) then return false end
  if method == "hover" then
    return pcall(function() require("core.hover").lsp({ border = "rounded" }) end)
  end
  local picker_name = snacks_picker_map[method]
  if picker_name then
    local ok, snacks = pcall(require, "snacks")
    if ok and snacks.picker and type(snacks.picker[picker_name]) == "function" then
      return pcall(snacks.picker[picker_name])
    end
  end
  if type(vim.lsp.buf[method]) == "function" then
    return pcall(function() vim.lsp.buf[method]() end)
  end
  return false
end

local function jump_to_item(item)
  require("core.layout").jump_to_normal_window()
  vim.cmd("normal! m'")
  vim.cmd("edit " .. vim.fn.fnameescape(item.filename))
  vim.api.nvim_win_set_cursor(0, { item.lnum, math.max(0, (item.col or 1) - 1) })
end

local function show_results(items, title)
  if #items == 1 then
    jump_to_item(items[1])
    return
  end
  local ok, snacks = pcall(require, "snacks")
  if not ok or not snacks.picker then
    search.quickfix(items, title)
    return
  end
  local picker_items = {}
  for _, item in ipairs(items) do
    picker_items[#picker_items + 1] = {
      text = item.text or "",
      file = item.filename,
      pos = { item.lnum, math.max(0, (item.col or 1) - 1) },
    }
  end
  snacks.picker({
    title = title or "GraphQL Search",
    items = picker_items,
    format = "file",
    confirm = function(picker, picked)
      picker:close()
      if picked then jump_to_item({ filename = picked.file, lnum = picked.pos[1], col = picked.pos[2] + 1 }) end
    end,
  })
end

local function run_search(pattern, search_opts, title, fallback)
  search_opts = vim.tbl_extend("force", { bufnr = bufnr, pattern = pattern }, search_opts or {})
  search.search(search_opts, function(items, error)
    if error then
      if fallback then
        fallback()
      elseif not lsp_fallback("references") then
        notify.notify("no_source_def")
      end
      return
    end
    if not items or #items == 0 then
      if fallback then
        fallback()
      elseif not lsp_fallback("references") then
        notify.notify("no_source_def")
      end
      return
    end
    show_results(items, title)
  end)
end

vim.keymap.set("n", "gd", function()
  local cword = vim.fn.expand("<cword>")
  if cword == "" then return end
  run_search(
    search.definition_pattern(cword),
    { glob = "*.graphql" },
    "GraphQL Definition: " .. cword,
    function()
      if not lsp_fallback("definition") then
        notify.notify("no_source_def")
      end
    end
  )
end, vim.tbl_extend("force", opts, { desc = "Go to GraphQL Definition" }))

vim.keymap.set("n", "gr", function()
  local cword = vim.fn.expand("<cword>")
  if cword == "" then return end
  run_search(
    search.reference_pattern(cword),
    { literal = true, word = true, glob = "*.graphql" },
    "GraphQL References: " .. cword,
    function()
      if not lsp_fallback("references") then
        notify.notify("no_source_def")
      end
    end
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
      lsp_fallback("hover")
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
        lsp_fallback("hover")
        return
      end
      local lines = search.extract_block(content, item.lnum)
      if #lines == 0 then
        lsp_fallback("hover")
        return
      end
      require("core.hover").open_floating_preview(lines, "graphql", { border = "rounded" })
    end)
  end)
end, vim.tbl_extend("force", opts, { desc = "GraphQL Hover Definition" }))
