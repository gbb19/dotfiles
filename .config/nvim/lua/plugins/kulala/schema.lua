-- Searchable GraphQL root-field explorer backed by kulala-core-lsp completion.

local M = {}

local function notify(key, detail)
  require("core.notify").notify(key, detail, { title = "Kulala GraphQL" })
end

local function graphql_client(bufnr)
  for _, client in ipairs(vim.lsp.get_clients({ bufnr = bufnr })) do
    if client.name == "kulala-core-lsp" and client:supports_method("textDocument/completion", bufnr) then
      return client
    end
  end
end

---@param lines string[]
---@param cursor_line integer 1-based
---@return string[]|nil prefix
function M.request_prefix(lines, cursor_line)
  if type(lines) ~= "table" or #lines == 0 then return nil end
  cursor_line = math.max(1, math.min(tonumber(cursor_line) or 1, #lines))

  local block_start = 1
  for line = cursor_line, 1, -1 do
    if lines[line]:match("^%s*###") then
      block_start = line
      break
    end
  end

  local block_end = #lines
  for line = cursor_line + 1, #lines do
    if lines[line]:match("^%s*###") then
      block_end = line - 1
      break
    end
  end

  local method_line
  for line = block_start, block_end do
    if lines[line]:upper():match("^%s*GRAPHQL%s") or lines[line]:upper():match("^%s*POST%s") then
      method_line = line
      break
    end
  end
  if not method_line then return nil end

  local header_end
  for line = method_line + 1, block_end do
    if lines[line]:match("^%s*$") then
      header_end = line
      break
    end
  end
  if not header_end then return nil end

  local prefix = vim.list_slice(lines, block_start, header_end)
  if prefix[1] and prefix[1]:match("^%s*###") then
    prefix[1] = "### __KulalaSchemaExplorer"
  else
    table.insert(prefix, 1, "### __KulalaSchemaExplorer")
  end
  for index, line in ipairs(prefix) do
    local url = line:match("^(%s*GRAPHQL%s+.-)%s*$") or line:match("^(%s*POST%s+.-)%s*$")
    if url then
      if url:upper():match("^%s*POST%s") then
        url = url:gsub("^%s*[Pp][Oo][Ss][Tt]%s+", "GRAPHQL ")
      end
      if not url:upper():match("HTTP/%d") then url = url .. " HTTP/1.1" end
      prefix[index] = url
    end
  end
  return prefix
end

local function add_probe(lines, prefix, operation)
  if #lines > 0 and lines[#lines] ~= "" then lines[#lines + 1] = "" end
  vim.list_extend(lines, vim.deepcopy(prefix))
  lines[#lines + 1] = ("%s __KulalaSchemaExplorer {"):format(operation)
  lines[#lines + 1] = "  "
  local position = { line = #lines - 1, character = 2 }
  lines[#lines + 1] = "}"
  return position
end

local function documentation(item)
  if type(item.documentation) == "string" then return item.documentation end
  if type(item.documentation) == "table" and type(item.documentation.value) == "string" then
    return item.documentation.value
  end
  return ""
end

local function completion_items(operation, response)
  local source = type(response) == "table" and (response.items or response) or {}
  local items = {}
  local seen = {}

  for _, completion in ipairs(source) do
    local label = type(completion.label) == "string" and completion.label or nil
    if label and label ~= "" and not seen[label] then
      seen[label] = true
      local detail = type(completion.detail) == "string" and completion.detail or ""
      local docs = documentation(completion)
      items[#items + 1] = {
        text = table.concat({ operation, label, detail, docs }, " "),
        operation = operation,
        label = label,
        detail = detail,
        documentation = docs,
      }
    end
  end
  return items
end

local function detail_probe(original, prefix, item)
  local lines = vim.deepcopy(original)
  if #lines > 0 and lines[#lines] ~= "" then lines[#lines + 1] = "" end

  vim.list_extend(lines, vim.deepcopy(prefix))
  lines[#lines + 1] = ("%s __KulalaSchemaExplorerArguments {"):format(item.operation)
  lines[#lines + 1] = ("  %s("):format(item.label)
  lines[#lines + 1] = "    "
  local arguments_position = { line = #lines - 1, character = 4 }
  lines[#lines + 1] = "  ) {"
  lines[#lines + 1] = "    __typename"
  lines[#lines + 1] = "  }"
  lines[#lines + 1] = "}"

  vim.list_extend(lines, vim.deepcopy(prefix))
  lines[#lines + 1] = ("%s __KulalaSchemaExplorerFields {"):format(item.operation)
  lines[#lines + 1] = ("  %s {"):format(item.label)
  lines[#lines + 1] = "    "
  local fields_position = { line = #lines - 1, character = 4 }
  lines[#lines + 1] = "  }"
  lines[#lines + 1] = "}"
  return lines, arguments_position, fields_position
end

local function render_preview(bufnr, item, details)
  if not vim.api.nvim_buf_is_valid(bufnr) then return end
  local lines = {
    ("# %s.%s"):format(item.operation == "query" and "Query" or "Mutation", item.label),
    "",
  }

  if details.loading then
    lines[#lines + 1] = "_Loading arguments and fields..._"
  else
    lines[#lines + 1] = ("Type: `%s`"):format(item.detail ~= "" and item.detail or "Unknown")
    if item.documentation ~= "" then
      lines[#lines + 1] = ""
      vim.list_extend(lines, vim.split(item.documentation, "\n", { plain = true }))
    end

    lines[#lines + 1] = ""
    lines[#lines + 1] = ("## Arguments (%d)"):format(#details.arguments)
    lines[#lines + 1] = ""
    if #details.arguments == 0 then
      lines[#lines + 1] = "_No arguments._"
    else
      table.sort(details.arguments, function(a, b) return a.label < b.label end)
      for _, argument in ipairs(details.arguments) do
        local type_name = argument.detail ~= "" and (" → `%s`"):format(argument.detail) or ""
        lines[#lines + 1] = ("- `%s`%s"):format(argument.label, type_name)
        if argument.documentation ~= "" then
          for _, doc_line in ipairs(vim.split(argument.documentation, "\n", { plain = true })) do
            lines[#lines + 1] = "  " .. doc_line
          end
        end
      end
    end

    lines[#lines + 1] = ""
    lines[#lines + 1] = ("## Fields (%d)"):format(#details.fields)
    lines[#lines + 1] = ""
    if #details.fields == 0 then
      lines[#lines + 1] = "_No child fields (scalar/enum, or no field data available)._"
    else
      table.sort(details.fields, function(a, b) return a.label < b.label end)
      for _, field in ipairs(details.fields) do
        local type_name = field.detail ~= "" and (" → `%s`"):format(field.detail) or ""
        lines[#lines + 1] = ("- `%s`%s"):format(field.label, type_name)
        if field.documentation ~= "" then
          for _, doc_line in ipairs(vim.split(field.documentation, "\n", { plain = true })) do
            lines[#lines + 1] = "  " .. doc_line
          end
        end
      end
    end
  end

  vim.bo[bufnr].modifiable = true
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
  vim.bo[bufnr].filetype = "markdown"
  vim.bo[bufnr].modifiable = false
end

local function show_picker(items, source, explorer)
  table.sort(items, function(a, b)
    if a.operation ~= b.operation then return a.operation == "query" end
    return a.label < b.label
  end)

  local preview_cache = {}
  local function load_preview(item, callback)
    if explorer.closed or not vim.api.nvim_buf_is_valid(explorer.scratch) then return end
    local key = item.operation .. ":" .. item.label
    local cached = preview_cache[key]
    if cached then
      if cached.ready then
        callback(cached)
      else
        cached.callbacks[#cached.callbacks + 1] = callback
      end
      return
    end

    cached = {
      callbacks = { callback },
      arguments = {},
      fields = {},
      pending = 2,
      ready = false,
    }
    preview_cache[key] = cached

    local lines, arguments_position, fields_position = detail_probe(explorer.original, explorer.prefix, item)
    vim.api.nvim_buf_set_lines(explorer.scratch, 0, -1, false, lines)

    local function finish_part()
      cached.pending = cached.pending - 1
      if cached.pending > 0 then return end
      cached.ready = true
      for _, pending_callback in ipairs(cached.callbacks) do pending_callback(cached) end
      cached.callbacks = {}
    end

    explorer.client:request("textDocument/completion", {
      textDocument = { uri = vim.uri_from_bufnr(explorer.scratch) },
      position = arguments_position,
      context = { triggerKind = vim.lsp.protocol.CompletionTriggerKind.Invoked },
    }, function(_, response)
      if explorer.closed then return end
      cached.arguments = completion_items("argument", response)
      finish_part()
    end, source.buf)

    explorer.client:request("textDocument/completion", {
      textDocument = { uri = vim.uri_from_bufnr(explorer.scratch) },
      position = fields_position,
      context = { triggerKind = vim.lsp.protocol.CompletionTriggerKind.Invoked },
    }, function(_, response)
      if explorer.closed then return end
      cached.fields = completion_items("field", response)
      finish_part()
    end, source.buf)

    vim.defer_fn(function()
      if explorer.closed or cached.ready then return end
      cached.pending = 0
      cached.ready = true
      for _, pending_callback in ipairs(cached.callbacks) do pending_callback(cached) end
      cached.callbacks = {}
    end, 5000)
  end

  local environment = require("plugins.kulala.environment").get(source.buf) or "none"
  require("snacks").picker({
    title = ("GraphQL Schema [%s]"):format(environment),
    items = items,
    format = function(item)
      local tag = item.operation == "query" and "[Q] " or "[M] "
      local highlight = item.operation == "query" and "DiagnosticInfo" or "DiagnosticWarn"
      local result = {
        { tag, highlight },
        { item.label, "Normal" },
      }
      if item.detail ~= "" then result[#result + 1] = { "  " .. item.detail, "Comment" } end
      return result
    end,
    preview = function(ctx)
      if not vim.api.nvim_buf_is_valid(ctx.buf) then return end
      local item = ctx.item
      local target = item.operation .. ":" .. item.label
      vim.b[ctx.buf].kulala_schema_preview_target = target
      render_preview(ctx.buf, item, { loading = true, arguments = {}, fields = {} })
      load_preview(item, function(details)
        if vim.api.nvim_buf_is_valid(ctx.buf)
          and vim.b[ctx.buf].kulala_schema_preview_target == target
        then
          render_preview(ctx.buf, item, details)
        end
      end)
    end,
    confirm = function(picker, item)
      picker:close()
      if not item or not vim.api.nvim_buf_is_valid(source.buf) then return end
      vim.schedule(function()
        local target_win = vim.api.nvim_win_is_valid(source.win)
            and vim.api.nvim_win_get_buf(source.win) == source.buf
            and source.win
          or vim.fn.bufwinid(source.buf)
        if target_win == -1 then return end

        vim.api.nvim_set_current_win(target_win)
        if not pcall(vim.api.nvim_win_set_cursor, target_win, source.cursor) then return end
        vim.api.nvim_put({ item.label }, "c", true, true)
      end)
    end,
    on_close = function()
      explorer.closed = true
      explorer.cleanup()
    end,
  })
end

function M.open()
  local source = {
    buf = vim.api.nvim_get_current_buf(),
    win = vim.api.nvim_get_current_win(),
    cursor = vim.api.nvim_win_get_cursor(0),
  }
  local client = graphql_client(source.buf)
  if not client then
    notify("kulala_schema_lsp_missing")
    return
  end

  local original = vim.api.nvim_buf_get_lines(source.buf, 0, -1, false)
  local prefix = M.request_prefix(original, source.cursor[1])
  if not prefix then
    prefix = {
      "### __KulalaSchemaExplorer",
      "GRAPHQL {{URL}} HTTP/1.1",
      "",
    }
  end

  local scratch = vim.api.nvim_create_buf(false, true)
  vim.b[scratch].kulala_synthetic = true
  local source_path = vim.api.nvim_buf_get_name(source.buf)
  local source_dir = source_path ~= "" and vim.fs.dirname(source_path) or vim.fn.getcwd()
  vim.api.nvim_buf_set_name(
    scratch,
    vim.fs.joinpath(source_dir, (".kulala-schema-explorer-%d.http"):format(scratch))
  )
  vim.bo[scratch].filetype = "http"

  local synthetic = vim.deepcopy(original)
  local positions = {
    query = add_probe(synthetic, prefix, "query"),
    mutation = add_probe(synthetic, prefix, "mutation"),
  }
  vim.api.nvim_buf_set_lines(scratch, 0, -1, false, synthetic)

  local pending = 2
  local results = {}
  local errors = {}
  local completed = false

  local function cleanup()
    if vim.api.nvim_buf_is_valid(scratch) then vim.api.nvim_buf_delete(scratch, { force = true }) end
  end

  local function receive(operation)
    return function(err, response)
      if completed then return end
      if err then
        local detail = type(err) == "table" and err.message or err
        errors[#errors + 1] = tostring(detail)
      end
      vim.list_extend(results, completion_items(operation, response))
      pending = pending - 1
      if pending > 0 then return end

      completed = true
      if #results == 0 then
        cleanup()
        notify(#errors > 0 and "kulala_schema_failed" or "kulala_schema_empty", table.concat(errors, "\n"))
        return
      end
      show_picker(results, source, {
        client = client,
        scratch = scratch,
        original = original,
        prefix = prefix,
        cleanup = cleanup,
        closed = false,
      })
    end
  end

  for _, operation in ipairs({ "query", "mutation" }) do
    client:request("textDocument/completion", {
      textDocument = { uri = vim.uri_from_bufnr(scratch) },
      position = positions[operation],
      context = { triggerKind = vim.lsp.protocol.CompletionTriggerKind.Invoked },
    }, receive(operation), source.buf)
  end

  vim.defer_fn(function()
    if completed then return end
    completed = true
    cleanup()
    notify("kulala_schema_failed", "Completion request timed out")
  end, 10000)
end

return M
