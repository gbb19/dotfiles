-- Context-correct embedded GraphQL completion and safe field documentation.

local M = {}
local graphql_client

function M.health(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local checks = {}
  local has_failure = false
  local function add(ok, label, fix)
    if not ok then has_failure = true end
    checks[#checks + 1] = (ok and "✓ " or "✗ ") .. label .. (not ok and (" — " .. fix) or "")
  end
  add(vim.bo[bufnr].filetype == "http" or vim.bo[bufnr].filetype == "rest", "HTTP buffer", "use filetype http/rest")
  add(graphql_client(bufnr) ~= nil, "kulala-core-lsp completion", "restart LSP or check :LspInfo")
  local env_ok, env
  if vim.api.nvim_buf_is_valid(bufnr) then
    env_ok, env = pcall(function()
      return vim.api.nvim_buf_call(bufnr, function() return require("kulala.parser.env").get_env() end)
    end)
  end
  local has_url = false
  if env_ok and type(env) == "table" then
    for _, value in pairs(env) do
      if type(value) == "string" and value:match("^https?://") then has_url = true break end
    end
  end
  if not has_url and env_ok then
    for _, line in ipairs(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)) do
      local key = line:match("GRAPHQL%s+{{([^}]+)}}")
      if key and type(env[key]) == "string" and vim.trim(env[key]) ~= "" then has_url = true break end
    end
  end
  if not has_url then
    local process_url = vim.fn.getenv("URL")
    has_url = type(process_url) == "string" and process_url:match("^https?://") ~= nil
  end
  add(has_url, "active environment endpoint", "set a GraphQL URL in http-client.env.json")
  local cursor = vim.api.nvim_win_get_cursor(0)
  add(M.is_context(bufnr, cursor[1] - 1, cursor[2]), "GraphQL completion context", "place cursor inside a query selection")
  local message = table.concat(checks, "\n")
  vim.notify(message, has_failure and vim.log.levels.WARN or vim.log.levels.INFO, {
    title = "Kulala GraphQL Health",
  })
  return checks
end

graphql_client = function(bufnr)
  for _, client in ipairs(vim.lsp.get_clients({ bufnr = bufnr })) do
    if client.name == "kulala-core-lsp" and client:supports_method("textDocument/completion", bufnr) then
      return client
    end
  end
end

local function node_at(bufnr, row, col)
  pcall(function()
    local parser = vim.treesitter.get_parser(bufnr)
    parser:parse()
  end)
  local ok, node = pcall(vim.treesitter.get_node, {
    bufnr = bufnr,
    pos = { row, math.max(col - 1, 0) },
    ignore_injections = false,
  })
  return ok and node or nil
end

local function ancestor(node, wanted)
  while node do
    if wanted[node:type()] then return node end
    node = node:parent()
  end
end

local function direct_selection(node)
  for child in node:iter_children() do
    if child:named() and child:type() == "selection_set" then return child end
  end
end

local function header_before_selection(bufnr, node)
  local selection = direct_selection(node)
  if not selection then return nil end
  local start_row, start_col = node:range()
  local end_row, end_col = selection:range()
  local text = vim.api.nvim_buf_get_text(bufnr, start_row, start_col, end_row, end_col, {})
  return vim.trim(table.concat(text, " "):gsub("%s+", " "))
end

local function operation_context(bufnr, row, col)
  local node = node_at(bufnr, row, col)
  local selection = ancestor(node, { selection_set = true })
  if not selection then return nil end

  local definition = ancestor(selection, {
    operation_definition = true,
    fragment_definition = true,
  })
  if not definition then return nil end

  local operation = header_before_selection(bufnr, definition)
  if not operation or operation == "" then return nil end

  local fields = {}
  local cursor = selection:parent()
  while cursor and cursor ~= definition do
    if cursor:type() == "field" then
      local field = header_before_selection(bufnr, cursor)
      if field and field ~= "" then table.insert(fields, 1, field) end
    end
    cursor = cursor:parent()
  end
  return {
    definition = definition,
    fields = fields,
    operation = operation,
    selection = selection,
  }
end

local function text_operation_context(bufnr, row)
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, row + 1, false)
  for index = #lines, 1, -1 do
    local operation = lines[index]:match("^%s*(query%s+[%w_]+)%s*{%s*$")
      or lines[index]:match("^%s*(mutation%s+[%w_]+)%s*{%s*$")
    if operation then
      return { operation = vim.trim(operation), fields = {} }
    end
  end
end

local function request_prefix(bufnr, row)
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  return require("plugins.kulala.schema").request_prefix(lines, row + 1)
end

function M.build_probe(bufnr, row, col)
  if not vim.api.nvim_buf_is_valid(bufnr) then return nil end
  local filetype = vim.bo[bufnr].filetype
  if filetype ~= "http" and filetype ~= "rest" then return nil end

  local context = operation_context(bufnr, row, col) or text_operation_context(bufnr, row)
  local prefix = context and request_prefix(bufnr, row)
  if not context or not prefix then return nil end

  local lines = vim.deepcopy(prefix)
  lines[#lines + 1] = context.operation .. " {"
  for index, field in ipairs(context.fields) do
    lines[#lines + 1] = string.rep("  ", index) .. field .. " {"
  end

  local indent = string.rep("  ", #context.fields + 1)
  lines[#lines + 1] = indent
  local position = { line = #lines - 1, character = #indent }
  for index = #context.fields, 0, -1 do
    lines[#lines + 1] = string.rep("  ", index) .. "}"
  end
  return lines, position, context
end

function M.is_context(bufnr, row, col)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local cursor = row and { row + 1, col or 0 } or vim.api.nvim_win_get_cursor(0)
  return M.build_probe(bufnr, cursor[1] - 1, cursor[2]) ~= nil
end

local function cleanup(bufnr)
  if vim.api.nvim_buf_is_valid(bufnr) then vim.api.nvim_buf_delete(bufnr, { force = true }) end
end

function M.request(bufnr, row, col, callback)
  local client = graphql_client(bufnr)
  local lines, position = M.build_probe(bufnr, row, col)
  if not client or not lines then
    callback("GraphQL completion context unavailable")
    return function() end
  end

  local scratch = vim.api.nvim_create_buf(false, true)
  vim.b[scratch].kulala_synthetic = true
  local source_path = vim.api.nvim_buf_get_name(bufnr)
  local source_dir = source_path ~= "" and vim.fs.dirname(source_path) or vim.fn.getcwd()
  vim.api.nvim_buf_set_name(
    scratch,
    vim.fs.joinpath(source_dir, (".kulala-graphql-completion-%d.http"):format(scratch))
  )
  vim.bo[scratch].bufhidden = "wipe"
  vim.bo[scratch].swapfile = false
  vim.bo[scratch].filetype = "http"
  vim.api.nvim_buf_set_lines(scratch, 0, -1, false, lines)
  vim.lsp.buf_attach_client(scratch, client.id)

  local completed = false
  local timer
  local function finish(error, response)
    if completed then return end
    completed = true
    if timer and not timer:is_closing() then
      timer:stop()
      timer:close()
    end
    callback(error, response)
    cleanup(scratch)
  end

  local success, request_id = client:request("textDocument/completion", {
    textDocument = { uri = vim.uri_from_bufnr(scratch) },
    position = position,
    context = { triggerKind = vim.lsp.protocol.CompletionTriggerKind.Invoked },
  }, finish, bufnr)

  if not success and not completed then
    finish("GraphQL completion request failed")
  elseif not completed then
    timer = vim.defer_fn(function()
      finish("GraphQL completion request timed out")
    end, 5000)
  end

  return function()
    if completed then return end
    completed = true
    if timer and not timer:is_closing() then
      timer:stop()
      timer:close()
    end
    if request_id then client:cancel_request(request_id) end
    cleanup(scratch)
  end
end

function M.items(response)
  local source = type(response) == "table" and (response.items or response) or {}
  local items = {}
  for _, item in ipairs(source) do
    if type(item.label) == "string" and item.label ~= "" then
      item = vim.deepcopy(item)
      -- Synthetic probe ranges must never be applied to the user's document.
      item.textEdit = nil
      item.textEditText = nil
      item.additionalTextEdits = nil
      items[#items + 1] = item
    end
  end
  return items
end

local function field_name(bufnr, row, col)
  local field = ancestor(node_at(bufnr, row, col), { field = true })
  if not field then return nil end
  local text = vim.trim(vim.treesitter.get_node_text(field, bufnr))
  local alias = text:match("^[_%a][_%w]*%s*:%s*([_%a][_%w]*)")
  return alias or text:match("^([_%a][_%w]*)")
end

local function documentation(item)
  if type(item.documentation) == "string" then return item.documentation end
  if type(item.documentation) == "table" then return item.documentation.value end
  return nil
end

function M.hover()
  local bufnr = vim.api.nvim_get_current_buf()
  local cursor = vim.api.nvim_win_get_cursor(0)
  local row, col = cursor[1] - 1, cursor[2]
  local name = field_name(bufnr, row, col)
  if not name then
    require("core.notify").notify("kulala_hover_not_field")
    return
  end

  M.request(bufnr, row, col, function(error, response)
    if error then
      require("core.notify").notify("kulala_hover_failed", tostring(error))
      return
    end
    local match = vim.iter(M.items(response)):find(function(item) return item.label == name end)
    if not match then
      require("core.notify").notify("kulala_hover_empty", name)
      return
    end

    local lines = {
      ("## `%s`"):format(match.label),
      "",
      ("Type: `%s`"):format(match.detail or "Unknown"),
    }
    local docs = documentation(match)
    if docs and docs ~= "" then
      lines[#lines + 1] = ""
      vim.list_extend(lines, vim.split(docs, "\n", { plain = true }))
    else
      lines[#lines + 1] = ""
      lines[#lines + 1] = "_No schema documentation provided._"
    end
    vim.lsp.util.open_floating_preview(lines, "markdown", {
      border = "rounded",
      close_events = { "CursorMoved", "CursorMovedI", "BufHidden", "InsertCharPre" },
      focusable = false,
    })
  end)
end

M._test = {
  field_name = field_name,
  operation_context = operation_context,
}

return M
