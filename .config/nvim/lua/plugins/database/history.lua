-- In-memory database result history, navigation, and cleanup.

local M = {}
local state = require("plugins.database.state")
local results = require("plugins.database.results")

local history_win
local history_buf

---@param bufnr? integer
---@return DatabaseResultEntry[]
function M.get_results(bufnr) return results.entries(bufnr) end

---Compatibility name for callers that only need the ordered history list.
M.get_result_files = M.get_results

---@param entries DatabaseResultEntry[]
---@param current_buf integer
function M.show_history_popup(entries, current_buf)
  if #entries == 0 then return end
  if history_win and vim.api.nvim_win_is_valid(history_win) then vim.api.nvim_win_close(history_win, true) end
  if not history_buf or not vim.api.nvim_buf_is_valid(history_buf) then
    history_buf = vim.api.nvim_create_buf(false, true)
    vim.bo[history_buf].buftype = "nofile"
    vim.bo[history_buf].bufhidden = "wipe"
  end

  local lines = {}
  local current_index = 1
  for index, entry in ipairs(entries) do
    local marker = entry.bufnr == current_buf and "➔" or " "
    if entry.bufnr == current_buf then current_index = index end
    lines[#lines + 1] = ("%s [%d] %s"):format(marker, entry.counter, entry.title)
  end
  vim.bo[history_buf].modifiable = true
  vim.api.nvim_buf_set_lines(history_buf, 0, -1, false, lines)
  vim.bo[history_buf].modifiable = false

  local width = 30
  for _, line in ipairs(lines) do
    width = math.max(width, vim.fn.strdisplaywidth(line) + 4)
  end
  width = math.min(width, math.max(20, vim.o.columns - 4))
  local height = math.min(#lines, math.max(1, vim.o.lines - 4))
  history_win = vim.api.nvim_open_win(history_buf, false, {
    relative = "editor",
    width = width,
    height = height,
    row = math.max(0, vim.o.lines - height - 4),
    col = math.max(0, vim.o.columns - width - 4),
    style = "minimal",
    border = "rounded",
    title = " Query History ",
    title_pos = "center",
  })

  local namespace = vim.api.nvim_create_namespace("database_result_history_popup")
  vim.api.nvim_buf_clear_namespace(history_buf, namespace, 0, -1)
  local row = current_index - 1
  vim.hl.range(history_buf, namespace, "CursorLine", { row, 0 }, { row, -1 })

  local timer = vim.uv.new_timer()
  timer:start(
    2500,
    0,
    vim.schedule_wrap(function()
      if history_win and vim.api.nvim_win_is_valid(history_win) then vim.api.nvim_win_close(history_win, true) end
      if not timer:is_closing() then timer:close() end
    end)
  )
end

---@param direction -1|1
function M.cycle(direction)
  local bufnr = vim.api.nvim_get_current_buf()
  local entries = M.get_results(bufnr)
  if #entries == 0 then return end

  local current_index
  for index, entry in ipairs(entries) do
    if entry.bufnr == bufnr then
      current_index = index
      break
    end
  end
  if not current_index then return end

  local target_index = current_index + direction
  if target_index < 1 then target_index = #entries end
  if target_index > #entries then target_index = 1 end
  local target = entries[target_index]
  results.set_win_buf_safely(0, target.bufnr)
  target.owner.active = target
  M.show_history_popup(entries, target.bufnr)
end

function M.delete_current_result()
  local bufnr = vim.api.nvim_get_current_buf()
  if not results.is_result_buffer(bufnr) then
    vim.cmd("close")
    return
  end

  state.is_deleting_result = true
  local replacement = results.remove(bufnr)
  local win = vim.api.nvim_get_current_win()
  if replacement then
    results.set_win_buf_safely(win, replacement.bufnr)
  elseif vim.api.nvim_win_is_valid(win) then
    vim.wo[win].winfixbuf = false
    pcall(vim.api.nvim_win_close, win, true)
  end
  if vim.api.nvim_buf_is_valid(bufnr) then pcall(vim.api.nvim_buf_delete, bufnr, { force = true }) end
  state.is_deleting_result = false
  require("core.notify").notify("db_deleted_result")
end

function M.switch_result_history()
  local entries = M.get_results()
  if #entries == 0 then
    require("core.notify").notify("db_no_results_in_history")
    return
  end

  local items = {}
  for _, entry in ipairs(entries) do
    items[#items + 1] = {
      text = ("[%d] %s"):format(entry.counter, entry.title),
      entry = entry,
    }
  end
  vim.ui.select(items, {
    prompt = "Select Query Result:",
    format_item = function(item) return item.text end,
  }, function(choice)
    if choice and choice.entry then results.show(choice.entry, { focus = true }) end
  end)
end

function M.clear_all_results()
  local owner = results.owner_for_buffer()
  local entries = owner and owner.entries or {}
  if #entries == 0 then
    require("core.notify").notify("db_no_results_to_clear")
    return
  end

  vim.ui.select({ "Yes, clear all history", "No, cancel" }, {
    prompt = ("Are you sure you want to delete all %d query results?"):format(#entries),
  }, function(choice)
    if choice ~= "Yes, clear all history" then return end

    local result_win = results.result_window()
    if result_win then
      local displayed = results.entry(vim.api.nvim_win_get_buf(result_win))
      if displayed and displayed.owner == owner then
        vim.wo[result_win].winfixbuf = false
        pcall(vim.api.nvim_win_close, result_win, true)
      end
    end
    local count = results.clear(owner)
    require("core.notify").notify("db_cleared_all_results", ("(%d results)"):format(count))
  end)
end

return M
