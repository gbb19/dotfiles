-- Database SQL and in-memory result lifecycle autocommands.

local M = {}
local state = require("plugins.database.state")
local pane_owner_by_win = {}

local function results()
  return require("plugins.database.results")
end

local function is_result_window(win)
  return win
    and vim.api.nvim_win_is_valid(win)
    and results().is_result_buffer(vim.api.nvim_win_get_buf(win))
end

local function close_result_windows()
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if is_result_window(win) then
      pane_owner_by_win[win] = nil
      vim.wo[win].winfixbuf = false
      pcall(vim.api.nvim_win_close, win, true)
    end
  end
end

local function handle_sql_buf_enter(args)
  if vim.bo[args.buf].filetype ~= "sql" then return end
  local entry = results().active_for_source(args.buf)
  local result_win = results().result_window()

  if entry then
    if result_win then
      if vim.api.nvim_win_get_buf(result_win) ~= entry.bufnr then
        results().set_win_buf_safely(result_win, entry.bufnr)
      end
    elseif not results().is_user_closed(args.buf) then
      vim.schedule(function()
        if
          vim.api.nvim_buf_is_valid(args.buf)
          and vim.api.nvim_get_current_buf() == args.buf
          and not results().result_window()
        then
          results().show(entry)
        end
      end)
    end
  elseif result_win then
    close_result_windows()
  end
end

local function collect_windows()
  local normal_count = 0
  local result_wins = {}
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if is_result_window(win) then
      result_wins[#result_wins + 1] = win
    elseif vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_config(win).relative == "" then
      normal_count = normal_count + 1
    end
  end
  return normal_count, result_wins
end

local function handle_quit_pre()
  local normal_count = collect_windows()
  if normal_count <= 1 then close_result_windows() end
end

local function handle_win_closed(args)
  local win = tonumber(args.match)
  local owner_key = win and pane_owner_by_win[win]
  pane_owner_by_win[win] = nil
  if not state.is_deleting_result and owner_key then state.user_closed_by_sql[owner_key] = true end

  vim.schedule(function()
    local normal_count, result_wins = collect_windows()
    if normal_count == 0 and #result_wins > 0 then close_result_windows() end
  end)
end

local function handle_result_enter(args)
  local entry = results().entry(args.buf)
  if not entry then return end
  entry.owner.active = entry
  for _, win in ipairs(vim.fn.win_findbuf(args.buf)) do
    if vim.api.nvim_win_is_valid(win) then
      pane_owner_by_win[win] = entry.owner.key
      vim.wo[win].winfixbuf = true
    end
  end
end

---Register buffer setup and result-pane lifecycle events.
---@param opts { group: integer, setup_sql: function }
function M.setup(opts)
  vim.api.nvim_create_autocmd("FileType", {
    pattern = { "database_result", "database_explain" },
    group = opts.group,
    callback = require("plugins.database.buffers").setup_result,
  })

  vim.api.nvim_create_autocmd("FileType", {
    pattern = "sql",
    group = opts.group,
    callback = opts.setup_sql,
  })

  vim.api.nvim_create_autocmd("BufEnter", {
    pattern = "*",
    group = opts.group,
    callback = handle_sql_buf_enter,
  })

  vim.api.nvim_create_autocmd({ "BufEnter", "BufWinEnter" }, {
    pattern = "database-result://*",
    group = opts.group,
    callback = handle_result_enter,
  })

  vim.api.nvim_create_autocmd("QuitPre", {
    group = opts.group,
    callback = handle_quit_pre,
  })

  vim.api.nvim_create_autocmd("WinClosed", {
    group = opts.group,
    callback = handle_win_closed,
  })
end

return M
