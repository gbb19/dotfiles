local security = require("core.workspace_security")
local tabs = require("core.workspace_tabs")
local assertions = 0

local function check(condition, message)
  assertions = assertions + 1
  if not condition then error(message, 2) end
end

local function quit_closes_tab(command)
  local tabpage = vim.api.nvim_get_current_tabpage()
  local keys = vim.api.nvim_replace_termcodes(":" .. (command or "q") .. "<CR>", true, false, true)
  vim.api.nvim_feedkeys(keys, "xt", false)
  return not vim.api.nvim_tabpage_is_valid(tabpage)
end

local original_tab = vim.api.nvim_get_current_tabpage()
local original_cwd = vim.fn.getcwd()
local global_cwd = vim.fn.getcwd(-1, -1)
local initial_tabs = #vim.api.nvim_list_tabpages()
local temp_root = vim.fn.tempname()
local target_root = vim.fs.joinpath(temp_root, "repo-linked")
local target_cwd = vim.fs.joinpath(target_root, "packages", "app")
vim.fn.mkdir(vim.fs.joinpath(target_root, ".git"), "p")
vim.fn.writefile({ "ref: refs/heads/main" }, vim.fs.joinpath(target_root, ".git", "HEAD"))
vim.fn.mkdir(target_cwd, "p")
require("core.workspace_session").setup({ directory = vim.fs.joinpath(temp_root, "sessions") })
target_root = vim.uv.fs_realpath(target_root)
target_cwd = vim.uv.fs_realpath(target_cwd)

local ok, err = xpcall(function()
  check(not security.is_trusted(target_root), "an unrelated root should not start admitted")
  local admitted, admit_error = security.admit_root(target_root, { once = true })
  check(admitted, "explicit tab-session trust should admit a target: " .. tostring(admit_error))
  check(security.is_trusted(target_root), "the admitted root should be trusted for this process")

  local source_buffer = vim.api.nvim_get_current_buf()
  local tab_new_entered
  local tab_creation_events = {}
  local contract_group = vim.api.nvim_create_augroup("WorkspaceNativeTabContractTest", { clear = true })
  vim.api.nvim_create_autocmd({
    "WinLeave",
    "TabLeave",
    "WinNew",
    "WinEnter",
    "TabNew",
    "TabEnter",
    "BufNew",
    "BufAdd",
    "BufLeave",
    "BufEnter",
    "TabNewEntered",
  }, {
    group = contract_group,
    callback = function(args)
      tab_creation_events[#tab_creation_events + 1] = {
        event = args.event,
        event_buf = args.buf,
        current_buf = vim.api.nvim_get_current_buf(),
      }
      if args.event ~= "TabNewEntered" then return end
      tab_new_entered = {
        tabpage = vim.api.nvim_get_current_tabpage(),
        bufnr = vim.api.nvim_get_current_buf(),
        listed = vim.bo.buflisted,
        buftype = vim.bo.buftype,
        name = vim.api.nvim_buf_get_name(0),
      }
    end,
  })
  local opened, open_error, target_tab = tabs.open(target_root, target_cwd)
  vim.api.nvim_del_augroup_by_id(contract_group)
  check(opened and target_tab ~= nil, "a trusted worktree tab should open: " .. tostring(open_error))
  local target_placeholder = vim.api.nvim_get_current_buf()
  check(target_placeholder ~= source_buffer, "a workspace tab must receive a new buffer instead of sharing its source")
  check(
    tab_new_entered and tab_new_entered.tabpage == target_tab and tab_new_entered.bufnr == target_placeholder,
    "native workspace tab creation should preserve the TabNewEntered contract"
  )
  check(
    tab_new_entered.listed and tab_new_entered.buftype == "" and tab_new_entered.name == "",
    "the workspace tab should start with a normal listed unnamed buffer"
  )
  check(
    vim.deep_equal(tab_creation_events, {
      { event = "WinLeave", event_buf = source_buffer, current_buf = source_buffer },
      { event = "TabLeave", event_buf = source_buffer, current_buf = source_buffer },
      { event = "WinNew", event_buf = source_buffer, current_buf = source_buffer },
      { event = "WinEnter", event_buf = source_buffer, current_buf = source_buffer },
      { event = "TabNew", event_buf = source_buffer, current_buf = source_buffer },
      { event = "TabEnter", event_buf = source_buffer, current_buf = source_buffer },
      { event = "BufNew", event_buf = target_placeholder, current_buf = source_buffer },
      { event = "BufAdd", event_buf = target_placeholder, current_buf = source_buffer },
      { event = "BufLeave", event_buf = source_buffer, current_buf = source_buffer },
      { event = "BufEnter", event_buf = target_placeholder, current_buf = target_placeholder },
      { event = "TabNewEntered", event_buf = target_placeholder, current_buf = target_placeholder },
    }),
    "native workspace tab creation should retain :tabnew event order and buffer state"
  )
  check(#vim.api.nvim_list_tabpages() == initial_tabs + 1, "opening should create exactly one tab")
  check(tabs.label(original_tab) == "primary", "the launch tab indicator should be named primary")
  check(tabs.label(target_tab) == "repo-linked", "the linked tab indicator should use its worktree name")
  check(tabs.root() == target_root, "the new tab should own the target workspace root")
  check(vim.fn.getcwd() == target_cwd, "the new tab should use the preserved target tcd")
  check(vim.fn.getcwd(-1, -1) == global_cwd, "tcd must not change the process-global cwd")
  check(tabs.is_auxiliary(), "a non-owner worktree tab should be auxiliary")
  check(tabs.session_is_mixed(), "an auxiliary worktree tab should block process-level workspace restart")
  check(vim.o.showtabline == 2, "opening a worktree tab should keep Bufferline visible")
  local normal_windows = vim.tbl_filter(
    function(win) return vim.api.nvim_win_get_config(win).relative == "" end,
    vim.api.nvim_tabpage_list_wins(target_tab)
  )
  check(#normal_windows == 1, "the worktree dashboard should reuse the tab's only normal window")
  check(
    vim.api.nvim_win_get_config(vim.api.nvim_get_current_win()).relative == "" and vim.bo.filetype == "snacks_dashboard",
    "the worktree dashboard must not open as a floating editor above the placeholder"
  )
  check(
    vim.b[target_placeholder].workspace_tab_placeholder == true and tabs.buffer_root(target_placeholder) == target_root,
    "the new tab placeholder should be owned by the target workspace"
  )

  local reopened, reopen_error, reused_tab = tabs.open(target_root, target_root, { dashboard = false })
  check(reopened, "an existing worktree tab should be reusable: " .. tostring(reopen_error))
  check(reused_tab == target_tab, "opening the same worktree should focus its existing tab")
  check(#vim.api.nvim_list_tabpages() == initial_tabs + 1, "reusing a worktree tab must not duplicate it")
  check(vim.fn.getcwd() == target_root, "reusing a tab should update its tab-local cwd")

  local target_file = vim.fs.joinpath(target_root, "tracked.lua")
  local clean_target_file = vim.fs.joinpath(target_root, "clean.lua")
  vim.fn.writefile({ "return true" }, target_file)
  vim.fn.writefile({ "return false" }, clean_target_file)
  local target_buf = vim.fn.bufadd(target_file)
  local clean_target_buf = vim.fn.bufadd(clean_target_file)
  vim.fn.bufload(target_buf)
  vim.fn.bufload(clean_target_buf)
  vim.bo[target_buf].buflisted = true
  vim.bo[clean_target_buf].buflisted = true
  vim.b[target_buf].workspace_security_root = target_root
  vim.b[clean_target_buf].workspace_security_root = target_root
  vim.bo[target_buf].modified = true
  vim.api.nvim_set_current_buf(target_buf)
  check(
    vim.wait(1000, function() return not vim.api.nvim_buf_is_valid(target_placeholder) end, 20),
    "entering the first real worktree buffer should remove the tab placeholder"
  )
  local rendered_bufferline = _G.nvim_bufferline()
  check(
    rendered_bufferline:find("tracked.lua", 1, true) ~= nil,
    "Bufferline should render the real file opened from the worktree dashboard"
  )
  check(
    rendered_bufferline:find("[No Name]", 1, true) == nil,
    "Bufferline should not render an unowned placeholder from another tab"
  )
  check(
    vim.wait(1000, function()
      local ok_name, name = pcall(vim.api.nvim_tabpage_get_var, target_tab, "name")
      return ok_name and name == "repo-linked *"
    end, 20),
    "the worktree tab indicator should show a modified marker"
  )
  local tab_indicators = require("plugins.bufferline.workspace_tabs").render()
  local selected_indicator = vim
    .iter(tab_indicators)
    :find(function(item) return item.link == "BufferLineTabSelected" end)
  check(
    selected_indicator and selected_indicator.text:find("repo-linked", 1, true) ~= nil,
    "the active worktree indicator should use Bufferline's selected highlight"
  )
  check(tabs.buffer_belongs(target_buf), "a target buffer should belong to its worktree tab")
  require("plugins.bufferline")
  local buffer_filter = require("bufferline.config").get().options.custom_filter
  check(buffer_filter(target_buf), "Bufferline should show a target buffer in its owning worktree tab")
  local resume = require("plugins.snacks.resume")
  resume.clear()
  resume.state.files = { marker = target_root }

  vim.api.nvim_set_current_tabpage(original_tab)
  check(tabs.root() == tabs.owner_root, "returning should restore the owner workspace context")
  check(not tabs.buffer_belongs(target_buf), "the owner tab should reject auxiliary worktree buffers")
  check(not buffer_filter(target_buf), "Bufferline should hide auxiliary buffers from the owner tab")
  check(not buffer_filter(target_placeholder), "Bufferline should hide the target placeholder from the owner tab")
  check(not resume.has("files"), "picker resume state should be namespaced by workspace root")
  check(vim.fn.getcwd() == original_cwd, "the owner tab cwd should remain unchanged")

  vim.api.nvim_set_current_tabpage(target_tab)
  vim.cmd("tabclose!")
  check(
    vim.wait(1000, function() return not vim.api.nvim_buf_is_valid(clean_target_buf) end, 20),
    "closing a worktree tab should wipe its unmodified hidden buffers"
  )
  vim.fn.bufload(target_buf)
  vim.bo[target_buf].buflisted = true
  vim.b[target_buf].workspace_security_root = target_root
  check(tabs.has_auxiliary_buffers(), "listed target buffers should keep the session guard active after tab close")
  vim.bo[target_buf].modified = false
  vim.api.nvim_buf_delete(target_buf, { force = true })
  check(not tabs.session_is_mixed(), "the restart guard should clear after auxiliary tabs and buffers are gone")

  -- Three-tab lifecycle: close the middle worktree, reopen it, exercise every
  -- safety blocker, then close the final auxiliary tab and resume sessions.
  local owner_dir = vim.fs.basename(tabs.owner_root)
  local middle_root = vim.fs.joinpath(temp_root, owner_dir .. "-refill-performance")
  local last_root = vim.fs.joinpath(temp_root, owner_dir .. "-machine-error")
  vim.fn.mkdir(vim.fs.joinpath(middle_root, ".git"), "p")
  vim.fn.mkdir(vim.fs.joinpath(last_root, ".git"), "p")
  vim.fn.writefile({ "ref: refs/heads/main" }, vim.fs.joinpath(middle_root, ".git", "HEAD"))
  vim.fn.writefile({ "ref: refs/heads/main" }, vim.fs.joinpath(last_root, ".git", "HEAD"))
  middle_root = vim.uv.fs_realpath(middle_root)
  last_root = vim.uv.fs_realpath(last_root)
  check(security.admit_root(middle_root, { once = true }), "the middle worktree should be admitted")
  check(security.admit_root(last_root, { once = true }), "the final worktree should be admitted")

  local opened_middle, middle_error, middle_tab = tabs.open(middle_root, middle_root, { dashboard = false })
  check(opened_middle, "the middle worktree tab should open: " .. tostring(middle_error))
  local middle_placeholder = vim.api.nvim_get_current_buf()
  local opened_last, last_error, last_tab = tabs.open(last_root, last_root, { dashboard = false })
  check(opened_last, "the final worktree tab should open: " .. tostring(last_error))
  check(#vim.api.nvim_list_tabpages() == initial_tabs + 2, "A -> B -> C should create three workspace tabs")
  check(tabs.label(middle_tab) == "refill-performance", "B should strip the primary repo prefix from its label")
  check(tabs.label(last_tab) == "machine-error", "C should strip the primary repo prefix from its label")

  local lsp_lifecycle = require("core.workspace_lsp")
  local original_stop_orphaned = lsp_lifecycle.stop_orphaned
  local cleanup_roots = {}
  lsp_lifecycle.stop_orphaned = function(root, opts)
    cleanup_roots[root] = opts.root_active(root) and "active" or "orphan"
    return 1
  end
  vim.api.nvim_set_current_tabpage(middle_tab)
  local closed_middle = quit_closes_tab()
  local orphan_lsp_cleanup = vim.wait(1000, function() return cleanup_roots[middle_root] ~= nil end, 20)
  lsp_lifecycle.stop_orphaned = original_stop_orphaned
  check(closed_middle, ":q should close the middle worktree after safety checks pass")
  check(orphan_lsp_cleanup, "closing a worktree tab should run orphan LSP cleanup")
  check(cleanup_roots[middle_root] == "orphan", "the closed worktree root should no longer be active")
  check(cleanup_roots[last_root] == nil, "closing B must not clean up C's LSP clients")
  check(not vim.api.nvim_tabpage_is_valid(middle_tab), "closing B should preserve A and C while removing B")
  check(vim.api.nvim_tabpage_is_valid(last_tab), "closing the middle tab must preserve the final worktree tab")
  check(tabs.session_is_mixed(), "process-level restart should remain blocked while C is still open")
  check(
    vim.wait(1000, function() return not vim.api.nvim_buf_is_valid(middle_placeholder) end, 20),
    "closing the middle tab should clean its hidden placeholder"
  )

  local reopened_middle, reopen_middle_error, reopened_middle_tab =
    tabs.open(middle_root, middle_root, { dashboard = false })
  check(reopened_middle, "the closed middle worktree should reopen: " .. tostring(reopen_middle_error))
  local middle_file = vim.fs.joinpath(middle_root, "modified.lua")
  vim.fn.writefile({ "return true" }, middle_file)
  local middle_buf = vim.fn.bufadd(middle_file)
  vim.fn.bufload(middle_buf)
  vim.bo[middle_buf].buflisted = true
  vim.b[middle_buf].workspace_security_root = middle_root
  vim.api.nvim_set_current_buf(middle_buf)
  vim.cmd("split")
  local split_count = #vim.tbl_filter(
    function(win) return vim.api.nvim_win_get_config(win).relative == "" end,
    vim.api.nvim_tabpage_list_wins(0)
  )
  local split_closed_tab = quit_closes_tab()
  check(not split_closed_tab, ":q with multiple normal windows should close only the current split")
  check(
    #vim.tbl_filter(
        function(win) return vim.api.nvim_win_get_config(win).relative == "" end,
        vim.api.nvim_tabpage_list_wins(0)
      ) == split_count - 1,
    "native :q split behavior should remain unchanged inside a worktree tab"
  )
  vim.bo[middle_buf].modified = true
  check(
    not require("core.workspace_tab_close").guard(tabs, reopened_middle_tab),
    "the native quit guard should detect the modified worktree buffer for :q"
  )
  check(
    require("core.workspace_tab_close").guard(tabs, reopened_middle_tab, { write_type = "single_write" }),
    "the quit guard should allow :wq when the current buffer is the modified buffer"
  )
  check(
    require("core.workspace_tab_close").guard(tabs, reopened_middle_tab, { write_type = "all_write" }),
    "the quit guard should allow :wqa when buffers will be written"
  )
  local closed_modified = quit_closes_tab("q")
  check(not closed_modified, ":q should refuse a worktree with modified buffers")
  check(vim.api.nvim_tabpage_is_valid(reopened_middle_tab), "a modified-buffer refusal must preserve the tab")
  vim.bo[middle_buf].modified = false

  local idle_term_buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(idle_term_buf)
  local idle_job = vim.fn.jobstart(vim.o.shell, { term = true, cwd = middle_root })
  vim.b[idle_term_buf].snacks_terminal = { cwd = middle_root }
  check(
    require("core.workspace_tab_close").guard(tabs, reopened_middle_tab),
    "safe close should allow closing a worktree tab with an idle terminal shell"
  )

  local active_term_buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_set_current_buf(active_term_buf)
  local active_job = vim.fn.jobstart({ vim.o.shell, "-c", "sleep 10 & wait" }, { term = true, cwd = middle_root })
  vim.b[active_term_buf].snacks_terminal = { cwd = middle_root }
  local closed_active_terminal = quit_closes_tab()
  check(not closed_active_terminal, "safe close should refuse a worktree with an active terminal command")
  check(vim.api.nvim_tabpage_is_valid(reopened_middle_tab), "a running-terminal refusal must preserve the tab")
  local force_closed_active = quit_closes_tab("q!")
  check(force_closed_active, ":q! should force close a worktree tab even with an active terminal command")
  pcall(vim.fn.jobstop, active_job)
  pcall(vim.fn.jobwait, { active_job }, 1000)
  pcall(vim.fn.jobstop, idle_job)
  pcall(vim.fn.jobwait, { idle_job }, 1000)
  if vim.api.nvim_buf_is_valid(active_term_buf) then vim.api.nvim_buf_delete(active_term_buf, { force = true }) end
  if vim.api.nvim_buf_is_valid(idle_term_buf) then vim.api.nvim_buf_delete(idle_term_buf, { force = true }) end
  -- Reopen tab B for remaining tests
  _, _, reopened_middle_tab = tabs.open(middle_root, middle_root, { dashboard = false })
  vim.api.nvim_set_current_buf(middle_buf)

  local previous_overseer = package.loaded["overseer"]
  package.loaded["overseer"] = {
    list_tasks = function()
      return { { cwd = middle_root, is_complete = function() return false end } }
    end,
  }
  local closed_task = quit_closes_tab()
  package.loaded["overseer"] = previous_overseer
  check(not closed_task, "safe close should refuse a worktree with a pending Overseer task")
  check(vim.api.nvim_tabpage_is_valid(reopened_middle_tab), "a running-task refusal must preserve the tab")

  local safely_closed_middle = quit_closes_tab("quit")
  check(safely_closed_middle, ":quit should close B after all blockers clear")
  check(
    vim.uv.fs_stat(require("core.workspace_session")._state_path(middle_root)) ~= nil,
    "safe :quit should save the worktree tab layout before closing"
  )
  check(vim.api.nvim_tabpage_is_valid(last_tab), "closing reopened B must keep C available")
  vim.api.nvim_set_current_tabpage(last_tab)
  local safely_closed_last = quit_closes_tab("quit!")
  check(safely_closed_last, ":quit! should close the final clean auxiliary tab")
  check(
    vim.wait(1000, function() return not tabs.session_is_mixed() end, 20),
    "closing the final auxiliary tab should clean hidden buffers and unblock restart"
  )
  check(tabs.root() == tabs.owner_root, "closing C should return to launch workspace A")
  check(
    require("core.workspace_tab_close").guard(tabs, original_tab),
    "launch workspace quitting should retain Neovim's native behavior"
  )

  local rejected_root = vim.fs.joinpath(temp_root, "untrusted-workspace")
  vim.fn.mkdir(vim.fs.joinpath(rejected_root, ".git"), "p")
  vim.fn.writefile({ "ref: refs/heads/main" }, vim.fs.joinpath(rejected_root, ".git", "HEAD"))
  rejected_root = vim.uv.fs_realpath(rejected_root)
  check(not security.is_trusted(rejected_root), "the rollback fixture should remain untrusted")

  local source_state = {
    tabpage = vim.api.nvim_get_current_tabpage(),
    win = vim.api.nvim_get_current_win(),
    bufnr = vim.api.nvim_get_current_buf(),
    cwd = vim.fn.getcwd(),
    global_cwd = vim.fn.getcwd(-1, -1),
    tab_count = #vim.api.nvim_list_tabpages(),
  }
  local known_buffers = {}
  for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
    known_buffers[bufnr] = true
  end

  local rejected, rejected_error, rejected_tab = tabs.open(rejected_root, rejected_root, { dashboard = false })
  check(not rejected and rejected_tab == nil, "an untrusted workspace tab should be rejected")
  check(
    tostring(rejected_error):find("target workspace is not trusted", 1, true) ~= nil,
    "a rejected workspace should retain its security failure"
  )
  check(
    vim.api.nvim_get_current_tabpage() == source_state.tabpage
      and vim.api.nvim_get_current_win() == source_state.win
      and vim.api.nvim_get_current_buf() == source_state.bufnr,
    "workspace rollback should restore the source tab, window, and buffer"
  )
  check(
    vim.fn.getcwd() == source_state.cwd and vim.fn.getcwd(-1, -1) == source_state.global_cwd,
    "workspace rollback should preserve tab-local and global cwd"
  )
  check(#vim.api.nvim_list_tabpages() == source_state.tab_count, "workspace rollback should close the rejected tab")
  local leaked_placeholder = vim.iter(vim.api.nvim_list_bufs()):find(
    function(bufnr)
      return not known_buffers[bufnr]
        and vim.api.nvim_buf_is_valid(bufnr)
        and vim.bo[bufnr].buflisted
        and vim.b[bufnr].workspace_tab_placeholder == true
    end
  )
  check(leaked_placeholder == nil, "workspace rollback should delete its listed placeholder buffer")
end, debug.traceback)

if vim.api.nvim_tabpage_is_valid(original_tab) then vim.api.nvim_set_current_tabpage(original_tab) end
pcall(vim.cmd, "cd " .. vim.fn.fnameescape(original_cwd))
vim.fn.delete(temp_root, "rf")
if not ok then error(err) end

print(("Worktree tab tests passed: %d assertions"):format(assertions))
