local M = {}

-- Standard notification levels
local levels = vim.log.levels

-- Pre-defined messages to ensure consistent terminology and severities across the configuration
M.messages = {
  imports_organized              = { "Organized imports successfully", levels.INFO },
  imports_added                  = { "Added missing imports successfully", levels.INFO },
  file_renamed                   = { "File renamed and imports updated successfully", levels.INFO },
  no_source_def                  = { "No source definition found", levels.WARN },
  error_source_def               = { "Error retrieving source definition", levels.ERROR },
  error_file_rename              = { "Error renaming file imports", levels.ERROR },
  error_disk_rename              = { "Error renaming file on disk", levels.ERROR },
  buffer_no_name                 = { "Buffer has no name", levels.WARN },
  file_already_exists            = { "File already exists", levels.ERROR },
  buffer_renamed                 = { "Buffer renamed to", levels.INFO },
  language_load_failed           = { "Failed to load language module", levels.ERROR },
  language_invalid_module        = { "Language module must return a table", levels.WARN },
  mason_installing               = { "Installing Mason package", levels.INFO },
  mason_installed                = { "Installed Mason package", levels.INFO },
  mason_install_failed           = { "Failed to install Mason package", levels.ERROR },
  config_snacks_failed           = { "Snacks failed to load", levels.ERROR },
  config_treesitter_failed       = { "Treesitter failed to load", levels.ERROR },
  config_completion_failed       = { "Completion failed to load", levels.ERROR },
  orgmode_load_failed            = { "Orgmode failed to load", levels.ERROR },
  orgmode_directory_missing      = { "Org directory does not exist", levels.WARN },
  orgmode_workspace_failed       = { "Could not open Org workspace", levels.ERROR },
  orgmode_workspace_admit_failed = { "Could not admit Org workspace", levels.WARN },
  org_export_copied              = { "Copied Org export to clipboard", levels.INFO },
  org_export_empty               = { "No Org content selected", levels.WARN },
  org_export_invalid_scope       = { "Invalid Org export scope", levels.WARN },
  org_export_not_org_buffer      = { "Current buffer is not an Org buffer", levels.WARN },
  org_export_pandoc_missing      = { "Pandoc is required for Org clipboard export", levels.ERROR },
  org_export_failed              = { "Org clipboard export failed", levels.ERROR },
  config_kulala_failed           = { "Kulala failed to load", levels.ERROR },
  project_config_trusted         = { "Trusted project config; restarting", levels.INFO },
  project_config_denied          = { "Denied project config", levels.WARN },
  project_config_trust_failed    = { "Could not update project config trust", levels.ERROR },
  project_config_load_failed     = { "Could not load trusted project config", levels.ERROR },
  workspace_action_blocked       = { "Blocked in Workspace Safe Mode", levels.WARN },
  workspace_status               = { "Workspace security", levels.INFO },
  workspace_trusted_once         = { "Trusted workspace for this Neovim process; restarting", levels.INFO },
  workspace_trusted              = { "Trusted workspace; restarting", levels.INFO },
  workspace_forgotten            = { "Forgot workspace trust; restarting safely", levels.INFO },
  workspace_trust_failed         = { "Could not update workspace trust", levels.ERROR },
  workspace_trust_empty          = { "No persistently trusted workspaces", levels.INFO },
  workspace_trust_removed        = { "Removed workspace trust", levels.INFO },
  workspace_restart_failed       = { "Could not restart Neovim; save changes and run :restart", levels.ERROR },
  workspace_change_blocked       = { "Could not change workspace safely", levels.WARN },
  workspace_change_pending       = { "Workspace changed in Safe Mode", levels.WARN },
  workspace_nested_nvim_failed   = { "Could not open isolated Neovim", levels.ERROR },
  workspace_buffers_kept         = { "Kept modified workspace buffers", levels.WARN },
  worktree_tab_close_blocked     = { "Could not close worktree tab safely", levels.WARN },
  worktree_tab_close_inspection_unavailable = { "Could not inspect terminal activity", levels.WARN },
  worktree_tab_session_saved     = { "Saved workspace session", levels.INFO },
  worktree_tab_session_save_failed = { "Could not save workspace session", levels.ERROR },
  worktree_tab_session_restored  = { "Restored workspace session", levels.INFO },
  worktree_tab_session_restore_failed = { "Could not restore workspace session", levels.ERROR },
  worktree_tab_session_restore_blocked = { "Could not restore workspace session safely", levels.WARN },
  worktree_tab_session_none      = { "No saved workspace session", levels.INFO },
  kulala_schema_lsp_missing      = { "kulala-core-lsp is not attached to this buffer", levels.WARN },
  kulala_schema_not_graphql      = { "Place the cursor inside a GRAPHQL request", levels.WARN },
  kulala_schema_empty            = { "No GraphQL query or mutation fields found; download the schema first", levels.WARN },
  kulala_schema_failed           = { "GraphQL schema search failed", levels.ERROR },
  kulala_schema_downloaded       = { "GraphQL schema ready", levels.INFO },
  kulala_completion_lsp_missing  = { "Kulala completion is not ready — kulala-core-lsp is not attached", levels.WARN },
  kulala_env_none                = { "No Kulala environments found", levels.WARN },
  kulala_request_cancel_failed   = { "Could not cancel Kulala request", levels.ERROR },
  kulala_inspect_failed          = { "Could not inspect the resolved request", levels.ERROR },
  kulala_hover_not_field         = { "Place the cursor on a GraphQL field", levels.INFO },
  kulala_hover_failed            = { "GraphQL field documentation failed", levels.ERROR },
  kulala_hover_empty             = { "No schema field information found for", levels.INFO },
  kulala_result_none             = { "No response history for this HTTP buffer", levels.INFO },
  kulala_result_active           = { "HTTP result", levels.INFO },
  kulala_result_deleted          = { "Deleted HTTP result", levels.INFO },
  kulala_result_renamed          = { "HTTP result renamed to", levels.INFO },
  kulala_result_locked           = { "Result pane is locked; return to the source buffer first", levels.INFO },
  kulala_example_request_unnamed = { "Name this request block with ### before saving an example", levels.WARN },
  kulala_example_saved           = { "Saved response example", levels.INFO },
  kulala_example_save_failed     = { "Could not save response example", levels.ERROR },
  kulala_example_run_failed      = { "Could not run request for response example", levels.ERROR },
  kulala_example_no_response     = { "Request completed without a savable HTTP response", levels.WARN },
  kulala_example_none            = { "No saved response examples for this project", levels.INFO },
  config_mason_failed            = { "Mason failed to load", levels.ERROR },
  config_mason_lspconfig_failed  = { "Mason LSP integration failed to load", levels.ERROR },
  config_module_failed           = { "Configuration module failed to load", levels.ERROR },
  diagnostic_missing             = { "No diagnostics found on this line", levels.INFO },
  diagnostic_copied              = { "Copied diagnostic to clipboard", levels.INFO },
  diffview_action_failed         = { "Diffview action failed", levels.ERROR },
  diffview_cache_cleared         = { "Base branch cache cleared for this branch", levels.INFO },
  diffview_open_diff             = { "Diffing against", levels.INFO },
  diffview_open_history          = { "File history against", levels.INFO },
  diffview_review_complete       = { "All changed files are reviewed", levels.INFO },
  file_path_copied               = { "Copied relative file path", levels.INFO },
  git_uncommitted                = { "Line has uncommitted changes", levels.WARN },
  git_not_repo                   = { "Not in a git repository", levels.ERROR },
  git_blame_failed               = { "Failed to run git blame for this line", levels.ERROR },
  git_open_merge                 = { "Opening feature merge commit", levels.INFO },
  git_open_commit                = { "Opening line commit (no merge commit found)", levels.INFO },
  git_branch_created             = { "Created and checked out branch", levels.INFO },
  git_branch_create_failed       = { "Could not create branch", levels.ERROR },
  git_branch_renamed             = { "Renamed branch", levels.INFO },
  git_branch_rename_failed       = { "Could not rename branch", levels.ERROR },
  git_branch_deleted             = { "Deleted branch", levels.INFO },
  git_branch_delete_failed       = { "Could not delete branch", levels.ERROR },
  git_branch_archive_review      = { "Branch is not fully merged", levels.WARN },
  git_branch_archived_deleted    = { "Archived and force-deleted branch", levels.WARN },
  git_branch_archive_failed      = { "Could not archive and delete branch", levels.ERROR },
  git_branch_archive_none        = { "No archived branches found", levels.INFO },
  git_branch_recovered           = { "Recovered local branch", levels.INFO },
  git_branch_recovery_failed     = { "Could not recover branch", levels.ERROR },
  git_branch_checked_out         = { "Checked out branch", levels.INFO },
  git_branch_checkout_failed     = { "Could not check out branch", levels.ERROR },
  git_commit_checked_out         = { "Checked out commit in detached HEAD", levels.INFO },
  git_commit_checkout_failed     = { "Could not check out commit", levels.ERROR },
  git_branch_fetch_failed        = { "Could not refresh remote branches", levels.ERROR },
  git_worktree_creating          = { "Creating worktree", levels.INFO },
  git_worktree_created           = { "Created worktree", levels.INFO },
  git_worktree_create_failed     = { "Could not create worktree", levels.ERROR },
  git_worktree_removing          = { "Removing worktree", levels.INFO },
  git_worktree_removed           = { "Removed worktree", levels.INFO },
  git_worktree_remove_failed     = { "Could not remove worktree", levels.ERROR },
  git_worktree_jump_failed       = { "Could not switch worktrees", levels.ERROR },
  git_worktree_fetching          = { "Fetching worktree remotes", levels.INFO },
  git_worktree_fetched           = { "Refreshed remote branches", levels.INFO },
  git_worktree_fetch_failed      = { "Could not fetch worktree remotes", levels.ERROR },
  git_worktree_prune_checking    = { "Checking prunable worktree metadata", levels.INFO },
  git_worktree_pruning           = { "Pruning expired worktree metadata", levels.INFO },
  git_worktree_pruned            = { "Pruned expired worktree metadata", levels.INFO },
  git_worktree_prune_empty       = { "No expired worktree metadata to prune", levels.INFO },
  git_worktree_prune_changed     = { "Prune candidates changed; review the new dry-run", levels.WARN },
  git_worktree_prune_failed      = { "Could not prune worktree metadata", levels.ERROR },
  pack_lock_read_failed          = { "Could not read lockfile", levels.ERROR },
  pack_lock_parse_failed         = { "Failed to parse lockfile JSON", levels.ERROR },
  pack_clean_success             = { "Successfully cleaned unused plugins", levels.INFO },
  pack_clean_failed              = { "Failed to clean plugins", levels.ERROR },
  pack_clean_no_unused           = { "All plugins are clean. No unused plugins found.", levels.INFO },
  pack_clean_cancelled           = { "Clean operation cancelled", levels.WARN },
  lsp_install_no_servers         = { "No LSP servers configured in language modules", levels.INFO },
  lsp_install_all_already        = { "All LSP servers are already installed", levels.INFO },
  lsp_install_starting           = { "Installing LSP servers", levels.INFO },
  dap_install_starting           = { "Installing DAP packages", levels.INFO },
  dap_adapter_missing            = { "JavaScript debug adapter is not installed", levels.ERROR },
  dap_no_breakpoints             = { "No breakpoints set", levels.INFO },
  -- Database messages
  db_no_connection               = { "No database connection bound to this buffer", levels.WARN },
  db_query_failed                = { "Database query failed", levels.ERROR },
  db_copied_csv                  = { "Copied query results as CSV (with headers) to clipboard", levels.INFO },
  db_copied_json                 = { "Copied query results as formatted JSON to clipboard", levels.INFO },
  db_bound                       = { "Bound database", levels.INFO },
  db_no_cached_data              = { "No original query data cached for this buffer", levels.WARN },
  db_no_table_under_cursor       = { "No table or alias found under the cursor", levels.WARN },
  db_table_not_found             = { "Table not found or no columns", levels.WARN },
  db_cache_cleared               = { "SQL column cache cleared", levels.INFO },
  db_no_configs                  = { "No database connection profiles found in .db file", levels.WARN },
  db_psql_missing                = { "psql command is not installed on the system", levels.ERROR },
  db_mysql_missing               = { "mysql command is not installed on the system", levels.WARN },
  db_sqlite_missing              = { "sqlite3 command is not installed on the system", levels.WARN },
  db_no_tables                   = { "No tables found in this database", levels.WARN },
  db_metadata_busy               = { "Database tables are already loading", levels.WARN },
  db_metadata_timeout            = { "Loading database tables timed out", levels.WARN },
  db_metadata_failed             = { "Could not load database tables", levels.ERROR },
  db_fixed_width_enabled         = { "Enabled fixed column width", levels.INFO },
  db_fixed_width_disabled        = { "Disabled fixed column width (restored original display)", levels.INFO },
  db_connection_failed           = { "Connection failed", levels.WARN },
  db_export_running              = { "A database export is already running for this buffer", levels.WARN },
  db_query_limit                 = { "Database process concurrency limit reached", levels.WARN },
  db_connecting                  = { "Connecting to database, please wait...", levels.WARN },
  db_connection_blocked          = { "Connection failed — use <leader>re to switch profile", levels.WARN },
  db_connection_change_blocked   = { "Wait for active database operations to exit before changing profiles", levels.WARN },
  db_connection_switch_stale     = { "Database profile switch cancelled because the source buffer changed", levels.WARN },
  db_empty_cell                  = { "Empty cell", levels.INFO },
  db_copied_cell                 = { "Copied full cell value to clipboard", levels.INFO },
  db_yanked_cell                 = { "Yanked full cell", levels.INFO },
  db_yanked_json                 = { "Yanked cell as formatted JSON", levels.INFO },
  db_executable_missing          = { "Executable not found for DB connection test", levels.WARN },
  db_operation_cancelled         = { "Operation cancelled", levels.WARN },
  db_result_renamed              = { "Query result renamed to", levels.INFO },
  db_deleted_result              = { "Deleted query result", levels.INFO },
  db_no_results_in_history       = { "No query results found in history", levels.INFO },
  db_no_results_to_clear         = { "No query results found to clear", levels.INFO },
  db_cleared_all_results         = { "Successfully cleared all query results from history", levels.INFO },
  db_copied_in_clause            = { "Copied SQL IN condition to clipboard", levels.INFO },
  db_copied_insert_statement     = { "Copied SQL INSERT statement to clipboard", levels.INFO },
  db_query_success_empty         = { "Query executed successfully (no rows returned)", levels.INFO },
  db_output_limit                = { "Database output exceeded the configured limit; process stopped", levels.ERROR },
  db_query_timeout               = { "Database query exceeded the configured timeout; process stopped", levels.ERROR },
  db_query_cancelled             = { "Database cancellation requested; waiting for process exit", levels.INFO },
  db_explain_unsafe              = { "EXPLAIN ANALYZE is limited to read-only SQL", levels.WARN },
  db_profile_permissions         = { "Database profile contains a password but is readable by other users", levels.ERROR },
  db_line_wrap_on                = { "Line wrap: ON", levels.INFO },
  db_line_wrap_off               = { "Line wrap: OFF", levels.INFO },
  load_env_success               = { "Environment variables loaded from", levels.INFO },
  load_env_not_found             = { "File not found", levels.ERROR },
}

--- Send a consistent user notification using pre-defined message keys
---@param key string Key from M.messages
---@param custom_err string|nil Optional detail text to append or use as body
---@param opts table|nil Optional overrides: { title, timeout }
function M.notify(key, custom_err, opts)
  local msg_data = M.messages[key]
  if not msg_data then
    -- Fallback for ad-hoc notifications if the key is not pre-defined
    vim.notify(key, levels.INFO)
    return
  end

  local text = msg_data[1]
  local level = msg_data[2]
  opts = opts or {}

  -- If snacks.notifier is available and a title is provided, use it for rich display
  local title = opts.title
  local timeout = opts.timeout
  local ok, snacks = pcall(require, "snacks")
  if ok and snacks.notifier and (title or custom_err) then
    local level_str = ({
      [levels.DEBUG] = "debug",
      [levels.INFO]  = "info",
      [levels.WARN]  = "warn",
      [levels.ERROR] = "error",
    })[level] or "info"

    -- Word-wrap long lines so the popup fits without horizontal scrolling
    local max_width = 60
    local body = custom_err or text
    local wrapped_lines = {}
    for _, line in ipairs(vim.split(body, "\n", { plain = true })) do
      if #line <= max_width then
        table.insert(wrapped_lines, line)
      else
        -- Break long line at word boundaries
        local remaining = line
        while #remaining > max_width do
          local cut = remaining:sub(1, max_width):match("^(.-)%s*$") or remaining:sub(1, max_width)
          local space = remaining:sub(1, max_width):find("%s[^%s]*$")
          if space and space > max_width * 0.5 then
            cut = remaining:sub(1, space - 1)
            remaining = remaining:sub(space + 1)
          else
            cut = remaining:sub(1, max_width)
            remaining = remaining:sub(max_width + 1)
          end
          table.insert(wrapped_lines, cut)
        end
        if #remaining > 0 then
          table.insert(wrapped_lines, remaining)
        end
      end
    end

    snacks.notifier.notify(table.concat(wrapped_lines, "\n"), level_str, {
      title   = title or text,
      timeout = timeout or 5000,
    })
    return
  end

  if custom_err then
    text = text .. ": " .. tostring(custom_err)
  end
  vim.notify(text, level)
end

--- Run a command or function with a visual loading notification and timeout safeguard
---@param opts table {title: string, message: string, run: string|function, event: string|nil, pattern: string|nil, timeout: number|nil}
function M.with_loading(opts)
  local snacks = require("snacks")
  local resolved = false
  local notif_id = snacks.notifier.notify(opts.message or "Executing background task...", "info", {
    title = opts.title or "System",
    icon = "⏳",
    keep = function() return not resolved end,
  })

  local timer = nil
  local group = nil

  local function resolve(success, msg)
    if resolved then return end
    resolved = true
    if timer then pcall(function() timer:close() end) end
    if group then pcall(vim.api.nvim_del_augroup_by_id, group) end

    if success then
      snacks.notifier.notify(msg or "Finished successfully!", "info", {
        id = notif_id,
        title = opts.title or "System",
        icon = "✔",
      })
    else
      snacks.notifier.notify(msg or "Operation failed or timed out", "warn", {
        id = notif_id,
        title = opts.title or "System",
        icon = "⚠️",
      })
    end
  end

  -- 1. Setup timeout fallback (default to 15 seconds)
  local timeout_ms = opts.timeout or 15000
  timer = vim.defer_fn(function()
    resolve(false, "Request timed out")
  end, timeout_ms)

  -- 2. Setup completion event listener if specified
  if opts.event then
    group = vim.api.nvim_create_augroup("LoadingResolve_" .. notif_id, { clear = true })
    vim.api.nvim_create_autocmd(opts.event, {
      pattern = opts.pattern,
      group = group,
      callback = function()
        resolve(true)
      end,
      once = true,
    })
  end

  -- 3. Execute the operation
  local status, err = pcall(function()
    if type(opts.run) == "string" then
      vim.cmd(opts.run)
    elseif type(opts.run) == "function" then
      opts.run(resolve)
    end
  end)

  if not status then
    resolve(false, tostring(err))
  elseif not opts.event and type(opts.run) ~= "function" then
    -- If it's a synchronous command and no event was provided, resolve immediately
    resolve(true)
  end
end

return M
