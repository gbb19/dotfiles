-- Database schema and table pickers.
-- Fuzzy schema searcher and interactive table browser.

local M = {}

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
    if ok and type(db.connection_generation) == "function" then
      value = db.connection_generation(bufnr)
    end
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
  if vim.b[source.buf].db_profile ~= source.profile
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
    local width = (not first or first < 0x80) and 1
      or (first < 0xE0 and 2)
      or (first < 0xF0 and 3)
      or 4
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
  if s:find("pg_catalog") or s:find("information_schema") or s:find("pgagent") or s:find("timescale") or s:find("^_%w+") then
    return true
  end

  -- Filter system & internal tables (Timescale chunks, columnstore, sqlite internal, pg internal)
  if n:find("^_timescaledb") or n:find("columnstore") or n:find("compressed") or n:find("^sqlite_") or n:find("^pg_") then
    return true
  end

  return false
end

--- Fuzzy search and browse database tables using Snacks picker.
--- @param opts? { view_only?: boolean }
function M.browse_tables(opts)
  opts = opts or {}
  local is_view_only = opts.view_only ~= false -- Default to View-Only inspection unless explicitly false

  local bufnr  = vim.api.nvim_get_current_buf()
  local source_win = vim.api.nvim_get_current_win()
  local db_url = connection_url(bufnr)
  if not db_url or db_url == "" then
    require("core.notify").notify("db_no_connection")
    return
  end
  local source = capture_source(bufnr, source_win, db_url)

  local shared = require("plugins.database.shared")
  shared.fetch_tables_async(db_url, bufnr, function(tables)
    if not source_is_current(source) then
      release_source_mark(source)
      return
    end
    if not tables or #tables == 0 then
      release_source_mark(source)
      require("core.notify").notify("db_no_tables")
      return
    end

    local items = {}
    for _, t in ipairs(tables) do
      if not is_internal_table(t.schema, t.name) then
        local display_name = (t.schema and t.schema ~= "") and (t.schema .. "." .. t.name) or t.name
        table.insert(items, {
          text = display_name,
          tbl_name = display_name,
          schema = t.schema,
          name = t.name,
        })
      end
    end

    if #items == 0 then
      release_source_mark(source)
      require("core.notify").notify("db_no_tables")
      return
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
        return ret
      end,
      preview = function(ctx)
        if not source_is_current(source) then return end
        if not vim.api.nvim_buf_is_valid(ctx.buf) then return end
        local tbl = ctx.item.tbl_name
        local p_bufnr = ctx.buf

        -- Store target name to prevent out-of-order async rendering
        vim.b[p_bufnr].preview_target = tbl
        vim.bo[p_bufnr].modifiable = true
        vim.api.nvim_buf_set_lines(p_bufnr, 0, -1, false, { "-- Loading columns for " .. tbl .. "..." })

        shared.fetch_columns_async(db_url, tbl, p_bufnr, function(columns)
          if not vim.api.nvim_buf_is_valid(p_bufnr) then return end

          if not source_is_current(source) then return end

          if vim.b[p_bufnr].preview_target == tbl then
            vim.bo[p_bufnr].modifiable = true
            if columns then
              local lines = shared.rows_to_display_lines(columns)
              table.insert(lines, 1, "-- Table Schema: " .. tbl)
              table.insert(lines, 2, "-- " .. string.rep("=", #tbl + 15))
              table.insert(lines, 3, "")
              vim.api.nvim_buf_set_lines(p_bufnr, 0, -1, false, lines)
              vim.bo[p_bufnr].filetype = "sql"
              vim.bo[p_bufnr].modifiable = false
            else
              vim.api.nvim_buf_set_lines(p_bufnr, 0, -1, false, { "-- Failed to load columns for " .. tbl })
            end
          end
        end)
      end,
      confirm = function(picker, item)
        picker:close()
        if not item or not item.tbl_name or not source_is_current(source) then
          release_source_mark(source)
          return
        end

        vim.schedule(function()
          if not source_is_current(source) then
            release_source_mark(source)
            return
          end

          if is_view_only then
            local query_text = string.format("SELECT * FROM %s LIMIT 50;", item.tbl_name)
            local snippet = "inspect_" .. (item.name or item.tbl_name):gsub("[^%w%s_-]", ""):gsub("%s+", "_")
            require("plugins.database.query").run_query_async(source.db_url, query_text, source.buf, snippet)
          else
            local row, col = source_insert_position(source)
            if not row then
              release_source_mark(source)
              return
            end
            vim.api.nvim_buf_set_text(source.buf, row, col, row, col, { item.tbl_name })
          end
          release_source_mark(source)
        end)
      end,
    })
  end)
end

--- View-only inspection mode (shortcut)
function M.inspect_tables()
  M.browse_tables({ view_only = true })
end

M._test = {
  capture_source = capture_source,
  source_is_current = source_is_current,
  source_insert_position = source_insert_position,
}

return M
