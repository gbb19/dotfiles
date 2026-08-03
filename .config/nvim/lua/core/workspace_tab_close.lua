-- Safety checks and session persistence for closing workspace tabs.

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

local function modified_buffers(tabs, root, tabpage, write_type)
  local visible = visible_buffers(tabpage)
  local current_buf = vim.api.nvim_get_current_buf()
  local names = {}
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    local should_ignore = false
    if write_type == "all_write" then
      should_ignore = true
    elseif write_type == "single_write" and bufnr == current_buf then
      should_ignore = true
    end

    if not should_ignore
      and vim.api.nvim_buf_is_valid(bufnr)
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

local function is_shell_process(pid)
  local sys_ok, result = pcall(function()
    return vim.system({ "ps", "-p", tostring(pid), "-o", "comm=" }):wait()
  end)
  if sys_ok and result and result.code == 0 and type(result.stdout) == "string" then
    local comm = vim.trim(result.stdout)
    local name = vim.fs.basename(comm):lower()
    local shells = { zsh = true, bash = true, sh = true, fish = true, csh = true, tcsh = true, dash = true, nu = true, elvish = true, pwsh = true }
    return shells[name] == true
  end
  return false
end

local function has_active_child_process(job)
  local ok, pid = pcall(vim.fn.jobpid, job)
  if not ok or type(pid) ~= "number" or pid <= 0 then
    return true
  end

  if not is_shell_process(pid) then
    return true
  end

  local sys_ok, result = pcall(function()
    return vim.system({ "pgrep", "-P", tostring(pid) }):wait()
  end)

  if sys_ok and result then
    if result.code == 0 and type(result.stdout) == "string" and result.stdout:match("%d+") ~= nil then
      return true
    end
    if result.code == 1 then
      return false
    end
  end

  return true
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
        if not ok or not status or status[1] == -1 then
          if has_active_child_process(job) then
            count = count + 1
          end
        end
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
  require("core.notify").notify(key, detail, { title = "Workspace Tabs" })
end

---@param tabs table
---@param tabpage integer
---@param opts? { quiet?: boolean, write_type?: string }
---@return boolean
---@return string|nil
function M.guard(tabs, tabpage, opts)
  local root = tabs.root(tabpage)
  if not root then return true, nil end

  local write_type = opts and opts.write_type
  local modified = modified_buffers(tabs, root, tabpage, write_type)
  if #modified > 0 then
    local detail = ("Save or discard %d modified buffer%s first:\n%s"):format(
      #modified,
      #modified == 1 and "" or "s",
      table.concat(modified, "\n")
    )
    if not (opts and opts.quiet) then notify("worktree_tab_close_blocked", detail) end
    return false, detail
  end

  local terminals = running_terminals(tabs, root, tabpage)
  local tasks, task_error = running_tasks(root)
  if task_error then
    if not (opts and opts.quiet) then notify("worktree_tab_close_blocked", task_error) end
    return false, task_error
  end
  if terminals > 0 or tasks > 0 then
    local detail = ("Stop active processes first: %d terminal%s, %d Overseer task%s"):format(
      terminals,
      terminals == 1 and "" or "s",
      tasks,
      tasks == 1 and "" or "s"
    )
    if not (opts and opts.quiet) then notify("worktree_tab_close_blocked", detail) end
    return false, detail
  end

  return true, nil
end

local function parse_quit_command(command)
  local first_word = vim.trim(command):match("^(%S+)")
  if not first_word then return false, false, nil end

  local is_bang = first_word:sub(-1) == "!"
  local base_cmd = is_bang and first_word:sub(1, -2) or first_word

  local quit_types = {
    q = "single",
    quit = "single",
    qa = "all",
    qall = "all",
    wq = "single_write",
    x = "single_write",
    xit = "single_write",
    wqa = "all_write",
    wqall = "all_write",
    xa = "all_write",
    xall = "all_write",
  }

  local write_type = quit_types[base_cmd]
  if not write_type then
    return false, false, nil
  end

  return true, is_bang, write_type
end

---@param tabs table
function M.on_cmdline_leave(tabs)
  local is_quit, is_bang, write_type = parse_quit_command(vim.fn.getcmdline())
  if vim.v.event.abort or vim.v.event.cmdtype ~= ":" or not is_quit then return end

  local tabpage = vim.api.nvim_get_current_tabpage()
  if tabs.is_transient(tabpage) then return end
  local current_win = vim.api.nvim_get_current_win()
  if vim.api.nvim_win_get_config(current_win).relative ~= "" then return end

  local normal_windows = 0
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tabpage)) do
    if vim.api.nvim_win_get_config(win).relative == "" then normal_windows = normal_windows + 1 end
  end
  if normal_windows > 1 then return end

  local allowed = true
  if not is_bang then
    allowed = M.guard(tabs, tabpage, { write_type = write_type })
  end
  if allowed then
    local saved, save_error = require("core.workspace_session").save({ quiet = true })
    if not saved and not is_bang then
      allowed = false
      notify("worktree_tab_close_blocked", "Could not save the workspace session: " .. tostring(save_error))
    end
  end
  if allowed then
    local children_closed, child_error = tabs.close_transient_children(tabpage)
    if not children_closed and not is_bang then
      allowed = false
      notify("worktree_tab_close_blocked", child_error or "Could not close a transient child view")
    end
  end
  if not allowed then vim.cmd("let v:event.abort = v:true") end
end

return M
