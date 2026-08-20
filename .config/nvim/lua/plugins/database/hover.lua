-- Database table schema hover UI.

local M = {}
local request_serial = 0
local active_requests = {}

local function get_identifier_under_cursor(bufnr, win)
  local line = vim.api.nvim_buf_get_lines(
    bufnr,
    vim.api.nvim_win_get_cursor(win)[1] - 1,
    vim.api.nvim_win_get_cursor(win)[1],
    false
  )[1] or ""
  local column = vim.api.nvim_win_get_cursor(win)[2] + 1
  local before = line:sub(1, column):match("([%w_%.]*)$") or ""
  local after = line:sub(column + 1):match("^([%w_%.]*)") or ""
  return before .. after
end

local function connection_url(bufnr)
  local value = vim.b[bufnr].db
  if type(value) == "table" then value = value.url or value[1] end
  return type(value) == "string" and value ~= "" and value or nil
end

local function connection_generation(bufnr)
  local generation = tonumber(vim.b[bufnr].db_connection_generation)
  if generation then return generation end
  local ok, db = pcall(require, "plugins.database.db")
  if ok and type(db.connection_generation) == "function" then return db.connection_generation(bufnr) end
  return 0
end

local function resolve_word_to_table(bufnr, word)
  if not word or word == "" then return nil end

  local parts = {}
  for part in string.gmatch(word, "[^%.]+") do
    parts[#parts + 1] = part
  end

  local shared = require("plugins.database.shared")
  if #parts == 1 then
    return shared.resolve_alias_in_buf(bufnr, parts[1])
  elseif #parts == 2 then
    local resolved = shared.resolve_alias_in_buf(bufnr, parts[1])
    return resolved ~= parts[1] and resolved or word
  elseif #parts >= 3 then
    return parts[1] .. "." .. parts[2]
  end
  return word
end

local function close_request(request)
  if not request then return end
  request.active = false
  if request.group then
    pcall(vim.api.nvim_del_augroup_by_id, request.group)
    request.group = nil
  end
  local request_win = request.float_win
  local float_buf = request.float_buf
  if request.float_win and vim.api.nvim_win_is_valid(request.float_win) then
    float_buf = vim.api.nvim_win_get_buf(request.float_win)
    pcall(vim.api.nvim_win_close, request.float_win, true)
  end
  request.float_win = nil
  if float_buf and vim.api.nvim_buf_is_valid(float_buf) then
    pcall(vim.api.nvim_buf_delete, float_buf, { force = true })
  end
  request.float_buf = nil
  local owns_active_slot = active_requests[request.buf] == request
  if owns_active_slot then
    active_requests[request.buf] = nil
    if vim.api.nvim_buf_is_valid(request.buf) then vim.b[request.buf].table_detail_request_id = nil end
  end
  if
    vim.api.nvim_buf_is_valid(request.buf)
    and (owns_active_slot or vim.b[request.buf].table_detail_win == request_win)
  then
    vim.b[request.buf].table_detail_win = nil
  end
end

local function request_is_current(request)
  if not request or not request.active then return false end
  if not vim.api.nvim_buf_is_valid(request.buf) or not vim.api.nvim_win_is_valid(request.win) then return false end
  if vim.api.nvim_win_get_tabpage(request.win) ~= vim.api.nvim_get_current_tabpage() then return false end
  if vim.api.nvim_win_get_buf(request.win) ~= request.buf then return false end
  if not vim.deep_equal(vim.api.nvim_win_get_cursor(request.win), request.cursor) then return false end
  if connection_url(request.buf) ~= request.db_url then return false end
  if
    vim.b[request.buf].db_profile ~= request.profile
    or vim.b[request.buf].db_service ~= request.service
    or vim.b[request.buf].db_file_path ~= request.db_file
  then
    return false
  end
  return connection_generation(request.buf) == request.generation
end

local function install_invalidation(request)
  request.group = vim.api.nvim_create_augroup("TableDetailHover_" .. request.id, { clear = true })
  vim.api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI", "BufLeave", "InsertEnter", "BufWipeout" }, {
    group = request.group,
    buf = request.buf,
    callback = function()
      if not request_is_current(request) then close_request(request) end
    end,
  })
  vim.api.nvim_create_autocmd("TabLeave", {
    group = request.group,
    callback = function()
      if not request_is_current(request) then close_request(request) end
    end,
  })
end

function M.show_table_detail()
  local bufnr = vim.api.nvim_get_current_buf()
  local source_win = vim.api.nvim_get_current_win()
  local db_url = connection_url(bufnr)
  if not db_url then
    require("core.notify").notify("db_no_connection")
    return
  end

  local previous = active_requests[bufnr]
  if previous then
    local same_context = request_is_current(previous)
    close_request(previous)
    if same_context then return end
  end
  local existing_win = vim.b[bufnr].table_detail_win
  if existing_win and vim.api.nvim_win_is_valid(existing_win) then
    vim.api.nvim_win_close(existing_win, true)
    vim.b[bufnr].table_detail_win = nil
    return
  end

  local cursor = vim.api.nvim_win_get_cursor(source_win)
  local full_identifier = get_identifier_under_cursor(bufnr, source_win)
  if full_identifier == "" then
    require("core.notify").notify("db_no_table_under_cursor")
    return
  end
  local resolved = resolve_word_to_table(bufnr, full_identifier)

  request_serial = request_serial + 1
  local request = {
    id = request_serial,
    buf = bufnr,
    win = source_win,
    cursor = cursor,
    identifier = resolved,
    db_url = db_url,
    profile = vim.b[bufnr].db_profile,
    service = vim.b[bufnr].db_service,
    db_file = vim.b[bufnr].db_file_path,
    generation = connection_generation(bufnr),
    active = true,
  }
  active_requests[bufnr] = request
  vim.b[bufnr].table_detail_request_id = request.id
  install_invalidation(request)

  local shared = require("plugins.database.shared")
  shared.fetch_columns_async(db_url, resolved, bufnr, function(rows)
    if not request_is_current(request) then
      close_request(request)
      return
    end
    if not rows or #rows == 0 then
      close_request(request)
      require("core.notify").notify("db_table_not_found", resolved)
      return
    end

    local display_lines = shared.rows_to_display_lines(rows)
    local width = 0
    for _, line in ipairs(display_lines) do
      width = math.max(width, vim.fn.strdisplaywidth(line))
    end

    local title = " Schema: " .. resolved .. " "
    width = math.max(25, vim.fn.strdisplaywidth(title) + 2, width)
    width = math.min(width, math.floor(vim.o.columns * 0.8))
    local height = math.max(1, math.min(#display_lines, math.floor(vim.o.lines * 0.8)))
    local top_line = vim.api.nvim_win_call(request.win, function() return vim.fn.line("w0") end)
    local screen_row = cursor[1] - top_line
    local row_pos = screen_row > height + 2 and -(height + 2) or 1

    local float_buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(float_buf, 0, -1, false, display_lines)
    vim.bo[float_buf].bufhidden = "wipe"
    vim.bo[float_buf].buftype = "nofile"
    vim.bo[float_buf].modifiable = false

    local win = vim.api.nvim_open_win(float_buf, false, {
      relative = "win",
      win = request.win,
      row = math.max(0, screen_row + row_pos),
      col = cursor[2],
      width = width,
      height = height,
      style = "minimal",
      border = "rounded",
      title = title,
      title_pos = "center",
    })
    request.float_win = win
    request.float_buf = float_buf
    vim.b[bufnr].table_detail_win = win
    require("core.hover").register(win, {
      source_win = request.win,
      source_buf = request.buf,
      close = function() close_request(request) end,
    })
  end)
end

M._test = {
  request_is_current = request_is_current,
  close_request = close_request,
  current_request = function(bufnr) return active_requests[bufnr] end,
}

return M
