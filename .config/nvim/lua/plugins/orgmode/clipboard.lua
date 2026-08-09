-- Org export helpers that copy rendered Markdown to the system clipboard.
--
-- Orgmode's built-in exporters operate on files. Keep that behavior intact
-- and use its documented custom-export callback with temporary Org/Markdown
-- files so visual selections and in-memory buffers are supported as well.

local M = {}
local setup_done = false
local pending_scope
local load_orgmode

local scope_labels = {
  heading = "Current heading",
  subtree = "Current subtree",
  file = "Whole file",
}

local function notify(key, detail)
  require("core.notify").notify(key, detail, { title = "Orgmode" })
end

local function is_visual_mode()
  return vim.fn.mode():match("[vV\22]") ~= nil
end

local function is_org_buffer(bufnr)
  return vim.api.nvim_buf_is_valid(bufnr) and vim.bo[bufnr].filetype == "org"
end

local function ensure_loaded(bufnr)
  local orgmode, err
  if load_orgmode then
    orgmode, err = load_orgmode(bufnr)
  else
    local orgmode_api = package.loaded["orgmode"]
    if orgmode_api then
      local ok, instance = pcall(orgmode_api.instance)
      orgmode, err = ok and instance or nil, ok and nil or instance
    else
      err = "Orgmode is not loaded"
    end
  end
  if not orgmode then
    notify("orgmode_load_failed", tostring(err))
    return nil
  end
  return orgmode
end

local function get_region_lines()
  local first = vim.fn.getpos("v")
  local last = vim.fn.getpos(".")
  local mode = vim.fn.mode()
  local lines = vim.fn.getregion(first, last, { type = mode })
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "x", false)
  return lines
end

local function get_section_range()
  -- This mirrors Orgmode's heading text-object boundary: a heading's section
  -- stops before its first child section, while a subtree includes children.
  local parsed, parser = pcall(vim.treesitter.get_parser, 0, "org", {})
  if not parsed then return nil end
  if not pcall(parser.parse, parser) then return nil end
  local found, node = pcall(vim.treesitter.get_node, { bufnr = 0, lang = "org" })
  if not found then return nil end
  while node and node:type() ~= "section" do
    node = node:parent()
  end
  if not node then return nil end

  local start_line, _, end_line, end_col = node:range()
  for i = 0, node:named_child_count() - 1 do
    local child = node:named_child(i)
    if child and child:type() == "section" then
      local child_start, _, _, child_end_col = child:range()
      end_line = child_start
      end_col = child_end_col
      break
    end
  end

  local start_range = start_line + 1
  local end_range = end_line + 1
  if end_col == 0 and start_line ~= end_line then
    end_range = end_range - 1
  end
  return { start_line = start_range, end_line = end_range }
end

local function get_scope_lines(scope, orgmode)
  local bufnr = scope.bufnr or vim.api.nvim_get_current_buf()
  if not is_org_buffer(bufnr) then
    return nil, "current buffer is not an Org buffer"
  end

  if scope.lines then
    return vim.deepcopy(scope.lines)
  end

  if scope.kind == "file" then
    return vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  end

  if bufnr ~= vim.api.nvim_get_current_buf() then
    return nil, "Org export must run in the current buffer"
  end

  if scope.kind == "subtree" then
    local ok, headline = pcall(orgmode.files.get_closest_headline, orgmode.files)
    if not ok or not headline then return nil, "no Org heading under the cursor" end
    return headline:get_lines()
  end

  if scope.kind == "heading" then
    local range = get_section_range()
    if not range then return nil, "no Org heading under the cursor" end
    return vim.api.nvim_buf_get_lines(bufnr, range.start_line - 1, range.end_line, false)
  end

  return nil, "unknown Org export scope: " .. tostring(scope.kind)
end

local function cleanup(paths)
  for _, path in ipairs(paths) do
    if path and path ~= "" then pcall(vim.fn.delete, path) end
  end
end

local function native_exporter(command, _, on_success, on_error)
  vim.system(command, { text = true }, vim.schedule_wrap(function(result)
    local output = {}
    for line in ((result.stdout or "") .. "\n" .. (result.stderr or "")):gmatch("[^\r\n]+") do
      output[#output + 1] = line
    end
    if result.code == 0 then
      if on_success then on_success(output) end
    elseif on_error then
      if #output == 0 then output[1] = ("Pandoc exited with code %d"):format(result.code) end
      on_error(output)
    end
  end))
end

local function run_export(scope)
  pending_scope = scope
  return M.copy_pending(native_exporter)
end

local function choose_scope(bufnr)
  vim.ui.select({ "Current heading", "Current subtree", "Whole file" }, {
    prompt = "Org export scope",
  }, function(choice)
    if not choice then return end
    local kind = choice == "Current heading" and "heading"
      or choice == "Current subtree" and "subtree"
      or "file"
    run_export({ bufnr = bufnr, kind = kind })
  end)
end

--- Open Orgmode's export prompt with a clipboard scope preselected.
function M.copy_export()
  local bufnr = vim.api.nvim_get_current_buf()
  if not is_org_buffer(bufnr) then
    notify("org_export_not_org_buffer")
    return
  end
  if not ensure_loaded(bufnr) then return end

  if is_visual_mode() then
    local lines = get_region_lines()
    if not lines or #lines == 0 then
      notify("org_export_empty")
      return
    end
    return run_export({ bufnr = bufnr, kind = "selection", lines = lines })
  end

  choose_scope(bufnr)
end

--- Execute the custom Orgmode exporter action for the pending clipboard scope.
---@param exporter fun(command: string[], target: string, on_success?: function, on_error?: function)
function M.copy_pending(exporter)
  local scope = pending_scope or {
    bufnr = vim.api.nvim_get_current_buf(),
    kind = "file",
  }
  pending_scope = nil

  local orgmode = ensure_loaded(scope.bufnr)
  if not orgmode then return end
  if vim.fn.executable("pandoc") ~= 1 then
    notify("org_export_pandoc_missing")
    return
  end

  local lines, scope_error = get_scope_lines(scope, orgmode)
  if not lines then
    notify("org_export_failed", scope_error)
    return
  end

  local input = vim.fn.tempname() .. ".org"
  local output = vim.fn.tempname() .. ".md"
  local written = vim.fn.writefile(lines, input)
  if written ~= 0 then
    cleanup({ input, output })
    notify("org_export_failed", "could not create temporary Org file")
    return
  end

  local command = {
    "pandoc",
    input,
    "--from=org",
    "--to=gfm",
    "--output",
    output,
  }

  local function on_success()
    local ok, output_lines = pcall(vim.fn.readfile, output)
    if not ok then
      cleanup({ input, output })
      notify("org_export_failed", tostring(output_lines))
      return
    end

    local content = table.concat(output_lines, "\n")
    vim.fn.setreg("+", content)
    vim.fn.setreg('"', content)
    cleanup({ input, output })
    notify("org_export_copied", scope_labels[scope.kind] or scope.kind)
  end

  local function on_error(errors)
    cleanup({ input, output })
    notify("org_export_failed", table.concat(errors or {}, "\n"))
  end

  local ok, err = pcall(exporter, command, output, on_success, on_error)
  if not ok then
    cleanup({ input, output })
    notify("org_export_failed", tostring(err))
  end
end

-- Test hook kept private from the user-facing command surface. It also makes
-- scope behavior testable without driving the interactive export menu.
function M._set_pending_scope(scope)
  pending_scope = scope
end

local function command_scope(opts)
  local bufnr = vim.api.nvim_get_current_buf()
  if not is_org_buffer(bufnr) then
    notify("org_export_not_org_buffer")
    return
  end
  if not ensure_loaded(bufnr) then return end

  local kind = vim.trim(opts.args or "")
  if kind == "selection" then
    if opts.range == 0 then
      notify("org_export_empty")
      return
    end
    local lines = vim.api.nvim_buf_get_lines(bufnr, opts.line1 - 1, opts.line2, false)
    return run_export({ bufnr = bufnr, kind = "selection", lines = lines })
  end

  if kind == "" then return M.copy_export() end
  if kind ~= "file" and kind ~= "heading" and kind ~= "subtree" then
    notify("org_export_invalid_scope", kind)
    return
  end
  run_export({ bufnr = bufnr, kind = kind })
end

---@param loader? fun(bufnr: integer): table|nil, string|nil
function M.setup(loader)
  if setup_done then return end
  setup_done = true
  load_orgmode = loader

  vim.api.nvim_create_user_command("OrgCopyExport", command_scope, {
    nargs = "?",
    range = true,
    complete = function() return { "file", "heading", "subtree", "selection" } end,
    desc = "Export Org content to clipboard",
  })

  vim.api.nvim_create_autocmd("FileType", {
    group = vim.api.nvim_create_augroup("OrgmodeClipboard", { clear = true }),
    pattern = "org",
    callback = function(args)
      vim.keymap.set({ "n", "x" }, "<leader>oy", M.copy_export, {
        buffer = args.buf,
        desc = "Org Export to Clipboard",
      })
    end,
  })
end

return M
