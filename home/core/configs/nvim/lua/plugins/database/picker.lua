-- Database schema and table pickers.
-- Fuzzy schema searcher and interactive table browser.

local M = {}

-- Table names from metadata are raw identifiers. Quote each component before
-- using one in SQL so PostgreSQL preserves case and embedded quotes stay safe.
local function quote_table_name(db_url, schema, name)
  local adapter = require("plugins.database.shared").get_adapter(db_url)
  local quote = adapter == "mysql" and "`" or '"'
  local function part(value)
    value = tostring(value)
    return quote .. value:gsub(quote, quote .. quote) .. quote
  end
  if schema and schema ~= "" then return part(schema) .. "." .. part(name) end
  return part(name)
end

local function connection_url(bufnr)
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then return nil end
  local value = vim.b[bufnr].db or vim.g.db
  if type(value) == "table" then value = value.url or value[1] end
  return type(value) == "string" and value ~= "" and value or nil
end

local function connection_generation(bufnr)
  local value = vim.b[bufnr].db_connection_generation
  if value == nil then
    local ok, db = pcall(require, "plugins.database.db")
    if ok and type(db.connection_generation) == "function" then value = db.connection_generation(bufnr) end
  end
  return tonumber(value) or 0
end

local function capture_source(bufnr, win, db_url)
  local cursor = vim.api.nvim_win_get_cursor(win)
  local ns = vim.api.nvim_create_namespace("database_table_picker")
  local mark = vim.api.nvim_buf_set_extmark(bufnr, ns, cursor[1] - 1, cursor[2], {
    right_gravity = true,
  })
  return {
    buf = bufnr,
    win = win,
    cursor = cursor,
    db_url = db_url,
    profile = vim.b[bufnr].db_profile,
    service = vim.b[bufnr].db_service,
    db_file = vim.b[bufnr].db_file_path,
    generation = connection_generation(bufnr),
    namespace = ns,
    mark = mark,
  }
end

local function source_is_current(source)
  if not source or not vim.api.nvim_buf_is_valid(source.buf) then return false end
  if not vim.api.nvim_win_is_valid(source.win) then return false end
  if vim.api.nvim_win_get_tabpage(source.win) ~= vim.api.nvim_get_current_tabpage() then return false end
  if vim.api.nvim_win_get_buf(source.win) ~= source.buf then return false end
  local current = connection_url(source.buf)
  if current ~= source.db_url then return false end
  if
    vim.b[source.buf].db_profile ~= source.profile
    or vim.b[source.buf].db_service ~= source.service
    or vim.b[source.buf].db_file_path ~= source.db_file
  then
    return false
  end
  return connection_generation(source.buf) == source.generation
end

local function source_insert_position(source)
  if not source_is_current(source) then return nil end
  local ok, position = pcall(vim.api.nvim_buf_get_extmark_by_id, source.buf, source.namespace, source.mark, {})
  if not ok or type(position) ~= "table" or #position < 2 then return nil end
  local line = vim.api.nvim_buf_get_lines(source.buf, position[1], position[1] + 1, false)[1] or ""
  local col = position[2]
  if col < #line then
    -- `nvim_put(..., 'c', true, true)` inserted after the character under the
    -- cursor.  Preserve that characterwise contract while still targeting the
    -- captured source buffer explicitly.  SQL identifiers are usually ASCII,
    -- but advance over a complete UTF-8 codepoint when the cursor is not.
    local first = line:byte(col + 1)
    local width = (not first or first < 0x80) and 1 or (first < 0xE0 and 2) or (first < 0xF0 and 3) or 4
    col = math.min(#line, col + width)
  end
  return position[1], col
end

local function release_source_mark(source)
  if source and vim.api.nvim_buf_is_valid(source.buf) then
    pcall(vim.api.nvim_buf_del_extmark, source.buf, source.namespace, source.mark)
  end
end

local function is_internal_table(schema, name)
  local s = (schema or ""):lower()
  local n = (name or ""):lower()

  -- Filter system & internal schemas
  if
    s:find("pg_catalog")
    or s:find("information_schema")
    or s:find("pgagent")
    or s:find("timescale")
    or s:find("^_%w+")
  then
    return true
  end

  -- Filter system & internal tables (Timescale chunks, columnstore, sqlite internal, pg internal)
  if
    n:find("^_timescaledb")
    or n:find("columnstore")
    or n:find("compressed")
    or n:find("^sqlite_")
    or n:find("^pg_")
  then
    return true
  end

  return false
end

local function start_progress(db_url, bufnr)
  local ok, progress = pcall(require, "fidget.progress")
  if not ok then
    return function() end
  end
  local shared = require("plugins.database.shared")
  local service = vim.b[bufnr].db_service or ""
  local label = service ~= "" and service or shared.get_service_name(db_url, vim.b[bufnr].db_profile)
  local handle = progress.handle.create({
    title = string.format("DB [%s]", label),
    message = "Loading database tables...",
    lsp_client = { name = "Database" },
  })
  local finished = false
  return function(message)
    if finished or not handle then return end
    finished = true
    handle.message = message
    vim.defer_fn(function()
      pcall(function() handle:finish() end)
    end, 1200)
  end
end

local function notify_metadata_failure(result, db_url)
  result = result or {}
  local notify = require("core.notify").notify
  if result.busy then
    notify("db_metadata_busy")
  elseif result.timed_out then
    notify("db_metadata_timeout")
  elseif not result.missing and not result.cancelled then
    local detail = vim.trim(require("plugins.database.uri").redact(result.stderr or "", db_url))
    notify("db_metadata_failed", detail ~= "" and detail:sub(1, 300) or nil)
  end
end

--- Fuzzy search and browse database tables using Snacks picker.
--- @param opts? { view_only?: boolean }
function M.browse_tables(opts)
  opts = opts or {}
  local is_view_only = opts.view_only ~= false -- Default to View-Only inspection unless explicitly false

  local bufnr = vim.api.nvim_get_current_buf()
  local source_win = vim.api.nvim_get_current_win()
  local db_url = connection_url(bufnr)
  if not db_url or db_url == "" then
    require("core.notify").notify("db_no_connection")
    return
  end
  local source = capture_source(bufnr, source_win, db_url)
  local finish_progress = start_progress(db_url, bufnr)

  local shared = require("plugins.database.shared")
  shared.fetch_tables_async(db_url, bufnr, { scope = "metadata_picker" }, function(tables, result)
    if not source_is_current(source) then
      release_source_mark(source)
      finish_progress("Cancelled")
      return
    end
    if not tables then
      release_source_mark(source)
      notify_metadata_failure(result, db_url)
      finish_progress(result and result.busy and "Already loading" or "Failed")
      return
    end
    if #tables == 0 then
      release_source_mark(source)
      require("core.notify").notify("db_no_tables")
      finish_progress("Done: no tables")
      return
    end

    local items = {}
    for _, t in ipairs(tables) do
      if not is_internal_table(t.schema, t.name) then
        local display_name = (t.schema and t.schema ~= "") and (t.schema .. "." .. t.name) or t.name
        table.insert(items, {
          text = display_name,
          tbl_name = display_name,
          sql_name = quote_table_name(db_url, t.schema, t.name),
          schema = t.schema,
          name = t.name,
          can_select = t.can_select,
        })
      end
    end

    if #items == 0 then
      release_source_mark(source)
      require("core.notify").notify("db_no_tables")
      finish_progress("Done: no user tables")
      return
    end

    finish_progress(string.format("Loaded %d tables", #items))

    -- Snacks may call preview on every cursor movement. Coalesce rapid moves
    -- and keep at most one column process active; when that process exits, only
    -- the newest pending table is loaded. This prevents held next/previous keys
    -- from exhausting the metadata process limit.
    local preview_generation = 0
    local preview_loading = false
    local preview_pending
    local preview_active_buf
    local preview_closed = false
    local closing_for_confirm = false

    local function render_preview(buf, lines, filetype)
      if not vim.api.nvim_buf_is_valid(buf) then return end
      vim.bo[buf].modifiable = true
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
      if filetype then vim.bo[buf].filetype = filetype end
      vim.bo[buf].modifiable = false
    end

    local function load_pending_preview()
      if preview_closed or preview_loading or not preview_pending then return end
      local request = preview_pending
      preview_pending = nil
      if
        request.generation ~= preview_generation
        or not source_is_current(source)
        or not vim.api.nvim_buf_is_valid(request.buf)
      then
        return
      end

      preview_loading = true
      preview_active_buf = request.buf
      shared.fetch_columns_async(db_url, request.table, request.buf, {
        scope = "metadata_picker_preview",
      }, function(columns)
        preview_loading = false
        preview_active_buf = nil

        if
          not preview_closed
          and request.generation == preview_generation
          and source_is_current(source)
          and vim.api.nvim_buf_is_valid(request.buf)
          and vim.b[request.buf].preview_target == request.table
        then
          if columns then
            local lines = shared.rows_to_display_lines(columns)
            table.insert(lines, 1, "-- Table Schema: " .. request.table)
            table.insert(lines, 2, "-- " .. string.rep("=", #request.table + 15))
            table.insert(lines, 3, "")
            render_preview(request.buf, lines, "sql")
          else
            render_preview(request.buf, { "-- Failed to load columns for " .. request.table })
          end
        end

        if not preview_closed and preview_pending then vim.defer_fn(load_pending_preview, 0) end
      end)
    end

    require("snacks").picker({
      title = is_view_only and "Inspect DB Schema & Tables (View Only)" or "Database Tables",
      items = items,
      format = function(item, picker)
        local ret = {}
        if item.schema and item.schema ~= "" and item.schema ~= "public" and item.schema ~= "main" then
          table.insert(ret, { item.schema .. ".", "SnacksPickerGitBranch" })
          table.insert(ret, { item.name, "Normal" })
        else
          table.insert(ret, { item.tbl_name, "Normal" })
        end
        if item.can_select == false then table.insert(ret, { "  [no SELECT]", "DiagnosticWarn" }) end
        return ret
      end,
      preview = function(ctx)
        if not source_is_current(source) then return end
        if not vim.api.nvim_buf_is_valid(ctx.buf) then return end
        local tbl = ctx.item.tbl_name
        local p_bufnr = ctx.buf

        preview_generation = preview_generation + 1
        local generation = preview_generation
        vim.b[p_bufnr].preview_target = tbl
        if ctx.item.can_select == false then
          preview_pending = nil
          render_preview(p_bufnr, {
            "-- Table: " .. tbl,
            "-- This connection has no SELECT access to this table or schema.",
          }, "sql")
          return
        end
        preview_pending = { generation = generation, table = tbl, buf = p_bufnr }
        render_preview(p_bufnr, { "-- Loading columns for " .. tbl .. "..." })

        vim.defer_fn(function()
          if not preview_closed and generation == preview_generation then load_pending_preview() end
        end, 100)
      end,
      confirm = function(picker, item)
        local selected = is_view_only and type(picker.selected) == "function" and picker:selected({ fallback = false })
          or {}
        closing_for_confirm = true
        picker:close()
        if (#selected < 2 and (not item or not item.tbl_name)) or not source_is_current(source) then
          release_source_mark(source)
          return
        end

        vim.schedule(function()
          if not source_is_current(source) then
            release_source_mark(source)
            return
          end

          if is_view_only then
            if #selected >= 2 then
              require("plugins.database.compare").open(selected, source, source_is_current)
              release_source_mark(source)
              return
            end
            if item.can_select == false then
              require("core.notify").notify("db_table_no_select", item.tbl_name)
              release_source_mark(source)
              return
            end
            local query_text = string.format("SELECT * FROM %s LIMIT 50;", item.sql_name)
            local snippet = "inspect_" .. (item.name or item.tbl_name):gsub("[^%w%s_-]", ""):gsub("%s+", "_")
            require("plugins.database.query").run_query_async(source.db_url, query_text, source.buf, snippet)
          else
            local row, col = source_insert_position(source)
            if not row then
              release_source_mark(source)
              return
            end
            vim.api.nvim_buf_set_text(source.buf, row, col, row, col, { item.sql_name })
          end
          release_source_mark(source)
        end)
      end,
      on_close = function()
        preview_closed = true
        preview_pending = nil
        if preview_active_buf and vim.api.nvim_buf_is_valid(preview_active_buf) then
          require("plugins.database.jobs").kill_for_buf(preview_active_buf, "metadata_picker_preview")
        end
        if not closing_for_confirm then release_source_mark(source) end
      end,
    })
  end)
end

--- View-only inspection mode (shortcut)
function M.inspect_tables() M.browse_tables({ view_only = true }) end

M._test = {
  quote_table_name = quote_table_name,
  capture_source = capture_source,
  source_is_current = source_is_current,
  source_insert_position = source_insert_position,
}

return M
