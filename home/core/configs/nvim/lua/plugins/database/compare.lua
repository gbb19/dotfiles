-- Show independently ordered table schemas side by side.

local M = {}
local active = {}
local views = {}
local serial = 0
local namespace = vim.api.nvim_create_namespace("database_schema_pairs")
local pair_colors = { "Identifier", "String", "Type", "Function", "Constant", "Statement" }

local function clean(value) return tostring(value or ""):gsub("[%c]", " ") end

local function pad(value, width)
  value = tostring(value or "")
  return value .. string.rep(" ", math.max(0, width - vim.fn.strdisplaywidth(value)))
end

local function display_detail(row)
  local detail = clean(row.detail)
  local nullable = detail:find("| nullable", 1, true) ~= nil
  detail = vim.trim(detail:gsub("%s*|%s*nullable", ""))
  if nullable then detail = detail .. " (nullable)" end
  if row.desc and row.desc ~= "" then detail = detail .. "  -- " .. clean(row.desc) end
  return detail
end

local function sorted_columns(names, columns)
  local ordered = {}
  for _, name in ipairs(names) do
    local rows = vim.list_extend({}, columns[name] or {})
    table.sort(rows, function(left, right)
      local left_name, right_name = left.col:lower(), right.col:lower()
      if left_name == right_name then return left.col < right.col end
      return left_name < right_name
    end)
    ordered[name] = rows
  end
  return ordered
end

local function field_key(table_name, column) return table_name .. "\0" .. column end

local function compatible(left, right)
  if left == right then return false end
  for table_name in pairs(left.rows) do
    if right.rows[table_name] then return false end
  end
  return true
end

local function group_fields(names, columns, links)
  local groups, by_name = {}, {}
  for _, table_name in ipairs(names) do
    for _, row in ipairs(columns[table_name] or {}) do
      local group = by_name[row.col]
      if not group then
        group = { rows = {} }
        by_name[row.col] = group
        groups[#groups + 1] = group
      end
      group.rows[table_name] = row
    end
  end
  local function find(field)
    for _, group in ipairs(groups) do
      local row = group.rows[field.table_name]
      if row and row.col == field.column then return group end
    end
  end
  for _, link in ipairs(links or {}) do
    local left, right = find(link.left), find(link.right)
    if left and right and compatible(left, right) then
      for table_name, row in pairs(right.rows) do
        left.rows[table_name] = row
      end
      for index, group in ipairs(groups) do
        if group == right then
          table.remove(groups, index)
          break
        end
      end
    end
  end

  local field_groups, pair_numbers = {}, {}
  local pair_count = 0
  for _, group in ipairs(groups) do
    local count = 0
    for table_name, row in pairs(group.rows) do
      field_groups[field_key(table_name, row.col)] = group
      count = count + 1
    end
    if count > 1 then
      pair_count = pair_count + 1
      pair_numbers[group] = pair_count
    end
  end
  return groups, field_groups, pair_numbers, pair_count
end

---@param names string[]
---@param columns table<string, table[]>
---@return string[]
local function format_schemas(names, columns, links)
  local groups, field_groups, pair_numbers, pair_count = group_fields(names, columns, links)
  columns = sorted_columns(names, columns)
  local tag_width = pair_count > 0 and (#tostring(pair_count) + 3) or 0
  local panels, max_rows = {}, 0
  for _, name in ipairs(names) do
    local rows = columns[name] or {}
    local field_width = vim.fn.strdisplaywidth("column")
    local fields = {}
    for index, row in ipairs(rows) do
      local group = field_groups[field_key(name, row.col)]
      local number = pair_numbers[group]
      local tag = number and ("[%d]"):format(number) or ""
      local prefix = pad(tag, tag_width)
      fields[index] = { row = row, prefix = prefix, number = number }
      field_width = math.max(field_width, vim.fn.strdisplaywidth(prefix .. row.col))
    end
    local cells = {}
    local heading = pad("column", field_width) .. "  type"
    local width = math.max(vim.fn.strdisplaywidth(name), vim.fn.strdisplaywidth(heading))
    for index, field in ipairs(fields) do
      local row = field.row
      cells[index] = pad(field.prefix .. row.col, field_width) .. "  " .. display_detail(row)
      width = math.max(width, vim.fn.strdisplaywidth(cells[index]))
    end
    panels[#panels + 1] = { name = name, heading = heading, cells = cells, fields = fields, width = width }
    max_rows = math.max(max_rows, #rows)
  end

  local function line(get_value)
    local parts = {}
    for index, panel in ipairs(panels) do
      parts[index] = pad(get_value(panel, index) or "", panel.width)
    end
    return table.concat(parts, " │ ")
  end

  local lines = {
    ("Table schemas · %d tables"):format(#names),
    "Columns A–Z  ·  same number and color = paired  ·  m pair  ·  u undo  ·  q close",
    "",
    line(function(panel) return panel.name end),
    line(function(panel) return string.rep("─", panel.width) end),
    line(function(panel) return panel.heading end),
    line(function(panel) return string.rep("─", panel.width) end),
  }
  local decorations, line_entries = {}, {}
  for row = 1, max_rows do
    local parts, entries, offset = {}, {}, 0
    for index, panel in ipairs(panels) do
      local value = pad(panel.cells[row] or "", panel.width)
      parts[#parts + 1] = value
      local field = panel.fields[row]
      if field then
        entries[#entries + 1] = {
          table_name = names[index],
          row = field.row,
          start_col = offset,
          end_col = offset + #value,
        }
        if field.number then
          decorations[#decorations + 1] = {
            line = #lines,
            start_col = offset,
            end_col = offset + #field.prefix + #field.row.col,
            group = pair_colors[(field.number - 1) % #pair_colors + 1],
          }
        end
      end
      offset = offset + #value + (index < #panels and #" │ " or 0)
    end
    lines[#lines + 1] = table.concat(parts, " │ ")
    line_entries[#lines] = entries
  end
  return lines, decorations, line_entries, groups, field_groups
end

local function set_lines(bufnr, lines)
  if not vim.api.nvim_buf_is_valid(bufnr) then return end
  vim.bo[bufnr].modifiable = true
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
  vim.bo[bufnr].modifiable = false
end

local function render(request)
  local lines, decorations, entries, groups, field_groups =
    format_schemas(request.names, request.columns, request.links)
  request.line_entries = entries
  request.groups = groups
  request.field_groups = field_groups
  set_lines(request.view_buf, lines)
  vim.api.nvim_buf_clear_namespace(request.view_buf, namespace, 0, -1)
  for _, mark in ipairs(decorations) do
    vim.api.nvim_buf_set_extmark(request.view_buf, namespace, mark.line, mark.start_col, {
      end_col = mark.end_col,
      hl_group = mark.group,
    })
  end
end

---Open side-by-side schemas for two or more picker items.
---@param items table[]
---@param source table
---@param source_is_current fun(source: table): boolean
function M.open(items, source, source_is_current)
  local names, seen = {}, {}
  for _, item in ipairs(items or {}) do
    local name = item.tbl_name
    if type(name) == "string" and name ~= "" and not seen[name] then
      seen[name] = true
      names[#names + 1] = name
    end
  end
  local notify = require("core.notify").notify
  if #names < 2 then
    notify("db_compare_need_two")
    return
  end
  if not source_is_current(source) then return end

  local old_view = views[source.buf]
  if old_view and vim.api.nvim_win_is_valid(old_view) then vim.api.nvim_win_close(old_view, true) end
  vim.api.nvim_set_current_win(source.win)
  vim.cmd("botright new")
  local view_win = vim.api.nvim_get_current_win()
  local view_buf = vim.api.nvim_get_current_buf()
  vim.bo[view_buf].buftype = "nofile"
  vim.bo[view_buf].bufhidden = "wipe"
  vim.bo[view_buf].buflisted = false
  vim.bo[view_buf].swapfile = false
  serial = serial + 1
  vim.api.nvim_buf_set_name(view_buf, ("database-compare://%d/%d"):format(source.buf, serial))
  vim.bo[view_buf].filetype = "database_compare"
  vim.wo[view_win].wrap = false
  vim.wo[view_win].cursorline = true
  views[source.buf] = view_win

  local request = { source = source, names = names, columns = {}, links = {}, view_buf = view_buf, ready = false }
  active[source.buf] = request
  vim.keymap.set(
    "n",
    "q",
    function() vim.api.nvim_win_close(view_win, true) end,
    { buf = view_buf, silent = true, desc = "Close table schemas" }
  )

  local function current()
    if
      active[source.buf] ~= request
      or not vim.api.nvim_buf_is_valid(view_buf)
      or not vim.api.nvim_win_is_valid(view_win)
    then
      return false
    end
    if not source_is_current(source) then
      active[source.buf] = nil
      set_lines(view_buf, { "Table schemas cancelled: SQL source or connection changed", "q close" })
      return false
    end
    return true
  end
  local function field_group(field)
    return request.field_groups and request.field_groups[field_key(field.table_name, field.row.col)]
  end
  local function label(field) return field.table_name .. "." .. field.row.col .. "  ·  " .. display_detail(field.row) end
  local function choose_target(field)
    if not current() then return end
    local source_group = field_group(field)
    if not source_group then return end
    local candidates = {}
    for _, group in ipairs(request.groups) do
      if compatible(source_group, group) then
        for _, table_name in ipairs(names) do
          local row = group.rows[table_name]
          if row then candidates[#candidates + 1] = { table_name = table_name, row = row } end
        end
      end
    end
    if #candidates == 0 then
      notify("db_compare_no_pair")
      return
    end
    vim.ui.select(candidates, { prompt = "Pair " .. label(field) .. " with:", format_item = label }, function(target)
      if not target or not current() then return end
      local left, right = field_group(field), field_group(target)
      if not left or not right or not compatible(left, right) then return end
      request.links[#request.links + 1] = {
        left = { table_name = field.table_name, column = field.row.col },
        right = { table_name = target.table_name, column = target.row.col },
      }
      render(request)
    end)
  end
  vim.keymap.set("n", "m", function()
    if not request.ready or not current() then return end
    local cursor = vim.api.nvim_win_get_cursor(view_win)
    local entries = request.line_entries and request.line_entries[cursor[1]]
    if not entries or #entries == 0 then
      notify("db_compare_select_field")
      return
    end
    for _, field in ipairs(entries) do
      if cursor[2] >= field.start_col and cursor[2] < field.end_col then
        choose_target(field)
        return
      end
    end
    if #entries == 1 then
      choose_target(entries[1])
    else
      vim.ui.select(entries, { prompt = "Choose field to pair:", format_item = label }, function(field)
        if field and current() then choose_target(field) end
      end)
    end
  end, { buf = view_buf, silent = true, desc = "Pair schema fields" })
  vim.keymap.set("n", "u", function()
    if not request.ready or not current() then return end
    if #request.links == 0 then
      notify("db_compare_no_pair_to_undo")
      return
    end
    table.remove(request.links)
    render(request)
  end, { buf = view_buf, silent = true, desc = "Undo last schema pair" })

  local shared = require("plugins.database.shared")
  local function load(index)
    if not current() then return end
    if index > #names then
      request.ready = true
      render(request)
      return
    end
    set_lines(view_buf, { ("Loading schema %d/%d: %s"):format(index, #names, names[index]), "q close" })
    shared.fetch_columns_async(source.db_url, names[index], source.buf, function(rows)
      if not current() then return end
      if not rows or #rows == 0 then
        set_lines(view_buf, { "Could not load schema for " .. names[index], "q close" })
        notify("db_compare_failed", names[index])
        return
      end
      request.columns[names[index]] = rows
      load(index + 1)
    end)
  end
  load(1)
end

vim.api.nvim_create_autocmd("BufWipeout", {
  group = vim.api.nvim_create_augroup("DatabaseSchemaCompare", { clear = true }),
  callback = function(args)
    local source_request = active[args.buf]
    if source_request then
      active[args.buf] = nil
      set_lines(source_request.view_buf, { "Table schemas cancelled: SQL source closed", "q close" })
    end
    for source_buf, request in pairs(active) do
      if request.view_buf == args.buf then
        active[source_buf] = nil
        views[source_buf] = nil
      end
    end
  end,
})

M._test = { format_schemas = format_schemas, active = active, namespace = namespace }

return M
