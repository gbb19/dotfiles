-- Safety checks for closing an auxiliary worktree tab.

local M = {}

local function normalize(path)
  local absolute = vim.fs.normalize(vim.fn.fnamemodify(path, ":p"))
  return vim.uv.fs_realpath(absolute) or absolute
end

local function path_within(path, root)
  if type(path) ~= "string" or path == "" then return false end
  path, root = normalize(path), normalize(root)
  return path == root or vim.startswith(path, root .. "/")
end

local function visible_buffers(tabpage)
  local visible = {}
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tabpage)) do
    visible[vim.api.nvim_win_get_buf(win)] = true
  end
  return visible
end

local function modified_buffers(tabs, root, tabpage)
  local visible = visible_buffers(tabpage)
  local names = {}
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(bufnr)
      and vim.api.nvim_buf_is_loaded(bufnr)
      and vim.bo[bufnr].modified
      and (tabs.buffer_root(bufnr) == root or visible[bufnr])
    then
      local name = vim.api.nvim_buf_get_name(bufnr)
      names[#names + 1] = name ~= "" and vim.fn.fnamemodify(name, ":~:.") or ("[Buffer %d]"):format(bufnr)
    end
  end
  table.sort(names)
  return names
end

local function terminal_cwd(bufnr)
  local metadata = vim.b[bufnr].snacks_terminal
  if type(metadata) == "table" and type(metadata.cwd) == "string" then return metadata.cwd end
  return vim.api.nvim_buf_get_name(bufnr):match("^term://(.-)//%d+:")
end

local function running_terminals(tabs, root, tabpage)
  local visible = visible_buffers(tabpage)
  local count = 0
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(bufnr) and vim.bo[bufnr].buftype == "terminal" then
      local belongs = tabs.buffer_root(bufnr) == root
        or path_within(terminal_cwd(bufnr), root)
        or visible[bufnr] == true
      local job = tonumber(vim.b[bufnr].terminal_job_id)
      if belongs and job then
        local ok, status = pcall(vim.fn.jobwait, { job }, 0)
        if not ok or not status or status[1] == -1 then count = count + 1 end
      end
    end
  end
  return count
end

local function running_tasks(root)
  if not package.loaded["overseer"] then return 0, nil end
  local ok, overseer = pcall(require, "overseer")
  if not ok or type(overseer.list_tasks) ~= "function" then return nil, "could not inspect Overseer tasks" end
  local listed, tasks = pcall(overseer.list_tasks)
  if not listed or type(tasks) ~= "table" then return nil, "could not inspect Overseer tasks" end

  local count = 0
  for _, task in ipairs(tasks) do
    if path_within(task.cwd, root) then
      local checked, complete = pcall(task.is_complete, task)
      if not checked or not complete then count = count + 1 end
    end
  end
  return count, nil
end

local function notify(key, detail)
  require("core.notify").notify(key, detail, { title = "Worktree Tabs" })
end

---@param tabs table
---@return boolean
---@return string|nil
function M.close(tabs)
  local tabpage = vim.api.nvim_get_current_tabpage()
  local root = tabs.root(tabpage)
  if not tabs.is_auxiliary(tabpage) then
    local detail = "The launch workspace tab cannot be closed with this action"
    notify("worktree_tab_close_blocked", detail)
    return false, detail
  end

  local modified = modified_buffers(tabs, root, tabpage)
  if #modified > 0 then
    local detail = ("Save or discard %d modified buffer%s first:\n%s"):format(
      #modified,
      #modified == 1 and "" or "s",
      table.concat(modified, "\n")
    )
    notify("worktree_tab_close_blocked", detail)
    return false, detail
  end

  local terminals = running_terminals(tabs, root, tabpage)
  local tasks, task_error = running_tasks(root)
  if task_error then
    notify("worktree_tab_close_blocked", task_error)
    return false, task_error
  end
  if terminals > 0 or tasks > 0 then
    local detail = ("Stop active processes first: %d terminal%s, %d Overseer task%s"):format(
      terminals,
      terminals == 1 and "" or "s",
      tasks,
      tasks == 1 and "" or "s"
    )
    notify("worktree_tab_close_blocked", detail)
    return false, detail
  end

  local ok, err = pcall(vim.cmd, "tabclose")
  if not ok then
    notify("worktree_tab_close_failed", tostring(err))
    return false, tostring(err)
  end
  notify("worktree_tab_closed", vim.fs.basename(root))
  return true, nil
end

return M
