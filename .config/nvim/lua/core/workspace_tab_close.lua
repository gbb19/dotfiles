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

local shell_names = {
  zsh = true, bash = true, sh = true, fish = true, csh = true, tcsh = true,
  dash = true, ksh = true, mksh = true, nu = true, elvish = true, xonsh = true,
  pwsh = true, powershell = true, cmd = true, wsl = true, command = true,
}

local function process_inspection(command, timeout)
  if vim.fn.executable(command[1]) ~= 1 then return nil, "inspection-unavailable" end
  local ok, result = pcall(function() return vim.system(command, { text = true }):wait(timeout or 100) end)
  if not ok or not result then return nil, "inspection-unavailable" end
  return result
end

local function process_name_state(name)
  if type(name) ~= "string" or name == "" then return nil, "inspection-unavailable" end
  name = vim.fs.basename(vim.trim(name)):lower():gsub("%.exe$", "")
  return shell_names[name] == true, shell_names[name] and "shell" or "active-child"
end

local function windows_snapshot_state(output)
  if type(output) ~= "string" or output == "" then return "inspection-unavailable" end
  local ok, snapshot = pcall(vim.json.decode, output)
  if not ok or type(snapshot) ~= "table" then return "inspection-unavailable" end

  local shell = process_name_state(snapshot.Name)
  if shell == nil then return "inspection-unavailable" end
  if not shell then return "active-child" end

  local child_count = tonumber(snapshot.ChildCount)
  if not child_count or child_count < 0 then return "inspection-unavailable" end
  return child_count > 0 and "active-child" or "idle-shell"
end

local function windows_process_command(pid)
  local powershell
  for _, command in ipairs({ "pwsh", "powershell" }) do
    if vim.fn.executable(command) == 1 then
      powershell = command
      break
    end
  end
  if not powershell then return nil end

  local script = table.concat({
    ("$process = Get-CimInstance Win32_Process -Filter 'ProcessId = %d'"):format(pid),
    "if ($null -eq $process) { exit 3 }",
    ("$children = @(Get-CimInstance Win32_Process -Filter 'ParentProcessId = %d')"):format(pid),
    "[pscustomobject]@{ Name = $process.Name; ChildCount = $children.Count } | ConvertTo-Json -Compress",
  }, "; ")
  return { powershell, "-NoLogo", "-NoProfile", "-NonInteractive", "-Command", script }
end

local function windows_process_state(pid)
  local command = windows_process_command(pid)
  if not command then return "inspection-unavailable" end
  local result = process_inspection(command, 1500)
  if not result or result.code ~= 0 then return "inspection-unavailable" end
  return windows_snapshot_state(result.stdout)
end

local function is_shell_process(pid)
  local result = process_inspection({ "ps", "-p", tostring(pid), "-o", "comm=" })
  if not result or result.code ~= 0 or type(result.stdout) ~= "string" then
    return nil, "inspection-unavailable"
  end
  return process_name_state(result.stdout)
end

local function has_active_child_process(job)
  -- Neovim exposes the argv used to start a terminal job even when the host
  -- blocks process inspection. A plain interactive shell is observably idle;
  -- an explicit `-c`/`-Command` child workload is active without requiring
  -- ps/pgrep.
  local info_ok, info = pcall(vim.fn.jobinfo, job)
  local argv = info_ok and info and info.cmd
  if type(argv) == "table" and #argv > 1 then
    for index = 2, #argv do
      local arg = tostring(argv[index]):lower()
      if arg == "-c" or arg == "/c" or arg == "-command" or arg == "-command:" then
        return "active-child"
      end
    end
  end

  local ok, pid = pcall(vim.fn.jobpid, job)
  if not ok or type(pid) ~= "number" or pid <= 0 then
    return "inspection-unavailable"
  end

  if vim.fn.has("win32") == 1 then return windows_process_state(pid) end

  local shell, shell_state = is_shell_process(pid)
  if shell == nil then return shell_state end
  if not shell then return "active-child" end

  local result, state = process_inspection({ "pgrep", "-P", tostring(pid) })
  if not result then return state end
  if result.code == 0 and type(result.stdout) == "string" and result.stdout:match("%d+") ~= nil then
    return "active-child"
  end
  if result.code == 1 then return "idle-shell" end
  return "inspection-unavailable"
end

local function running_terminals(tabs, root, tabpage)
  local visible = visible_buffers(tabpage)
  local count = 0
  local unavailable = 0
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(bufnr) and vim.bo[bufnr].buftype == "terminal" then
      local belongs = tabs.buffer_root(bufnr) == root
        or path_within(terminal_cwd(bufnr), root)
        or visible[bufnr] == true
      local job = tonumber(vim.b[bufnr].terminal_job_id)
      if belongs and job then
        local ok, status = pcall(vim.fn.jobwait, { job }, 0)
        if not ok or not status or status[1] == -1 then
          local state = has_active_child_process(job)
          if state == "active-child" then
            count = count + 1
          elseif state == "inspection-unavailable" then
            unavailable = unavailable + 1
          end
        end
      end
    end
  end
  return count, unavailable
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

  local terminals, unavailable = running_terminals(tabs, root, tabpage)
  if unavailable > 0 then
    local detail = ("Could not inspect %d terminal process%s; close the terminal or use :q!"):format(
      unavailable,
      unavailable == 1 and "" or "es"
    )
    if not (opts and opts.quiet) then notify("worktree_tab_close_inspection_unavailable", detail) end
    return false, detail
  end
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

M.inspect_terminal_job = function(job)
  return has_active_child_process(job)
end

M._test = {
  windows_process_command = windows_process_command,
  windows_snapshot_state = windows_snapshot_state,
}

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
