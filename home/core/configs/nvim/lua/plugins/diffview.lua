if not require("core.workspace_security").require_trusted("Git diff and history") then return end

-- Add diffview.nvim using built-in vim.pack
require("core.packages").add("diffview")

local diffview_ok, diffview = pcall(require, "diffview")
if diffview_ok then
  local utils = require("core.notify")
  local actions = require("diffview.actions")
  local navigation = require("plugins.diffview.navigation")
  local review = require("plugins.diffview.review")
  local view_tabs = require("plugins.diffview.tabs")
  local ns = vim.api.nvim_create_namespace("diffview_review")

  -- libuv callbacks run in Neovim's fast-event context.  Diffview's async
  -- implementation used to resume waiting listeners synchronously from such
  -- callbacks, which lets normal API calls (for example nvim_buf_is_valid)
  -- escape into the fast event and fail with E5560.
  local function patch_async_fast_callbacks()
    local async = require("diffview.async")
    local future = async.void(function() end)()
    local methods = getmetatable(future).__index
    local notify_all = methods.notify_all

    if type(notify_all) ~= "function" or methods._nvim_fast_event_safe then return end

    methods.notify_all = function(self, ok, ...)
      if not vim.in_fast_event() then return notify_all(self, ok, ...) end

      local values = { n = select("#", ...), ... }
      vim.schedule(function() notify_all(self, ok, unpack(values, 1, values.n)) end)
    end
    methods._nvim_fast_event_safe = true
  end

  patch_async_fast_callbacks()

  -- Diffview's line-history custom fold generator can produce fold ranges that
  -- exceed the buffer line count for specific historical commits, crashing the
  -- async pipeline with E16: Invalid range. Protect fold application.
  local function patch_window_custom_folds()
    local ok, window_mod = pcall(require, "diffview.scene.window")
    if not ok or not window_mod or not window_mod.Window then return end
    local Window = window_mod.Window
    if type(Window.apply_custom_folds) ~= "function" or Window._dotfiles_folds_patched then return end

    Window.apply_custom_folds = function(self)
      if
        self.file
        and self.file.custom_folds
        and not self:is_nulled()
        and vim.api.nvim_win_is_valid(self.id)
        and vim.wo[self.id].foldmethod == "manual"
      then
        pcall(vim.api.nvim_win_call, self.id, function()
          pcall(vim.cmd, "norm! zE")
          local bufnr = vim.api.nvim_win_get_buf(self.id)
          local line_count = vim.api.nvim_buf_is_valid(bufnr) and vim.api.nvim_buf_line_count(bufnr) or 0
          for _, fold in ipairs(self.file.custom_folds) do
            local start_line = fold[1]
            local end_line = math.min(fold[2], line_count)
            if start_line >= 1 and start_line <= end_line and end_line <= line_count then
              pcall(vim.cmd, string.format("%d,%dfold", start_line, end_line))
            end
          end
        end)
      end
    end
    Window._dotfiles_folds_patched = true
  end

  patch_window_custom_folds()

  local is_updating = false

  local function notify_action_error(error)
    -- string.gsub returns both the transformed string and replacement count.
    -- Assign first so the count cannot become notify's third `opts` argument.
    local detail = tostring(error):gsub("^Vim%b():", ""):gsub("^ ", "")
    utils.notify("diffview_action_failed", detail)
  end

  local function update_review_extmarks(view)
    if is_updating then return end
    is_updating = true

    if not review.supports(view) or not view.panel:buf_loaded() then
      is_updating = false
      return
    end
    local panel = view.panel
    local buf = panel.bufid

    -- Ensure buffer change listener is attached to update extmarks on panel redraw
    if not vim.b[buf].diffview_attached then
      vim.b[buf].diffview_attached = true
      vim.api.nvim_buf_attach(buf, false, {
        on_lines = function()
          vim.schedule(function() pcall(update_review_extmarks, view) end)
        end,
      })
    end

    -- Clear existing marks
    vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)

    if not panel.components then
      is_updating = false
      return
    end

    local comp_lists = {}
    if panel.components.conflicting and panel.components.conflicting.files then
      table.insert(comp_lists, panel.components.conflicting.files)
    end
    if panel.components.working and panel.components.working.files then
      table.insert(comp_lists, panel.components.working.files)
    end
    if panel.components.staged and panel.components.staged.files then
      table.insert(comp_lists, panel.components.staged.files)
    end

    if panel.listing_style == "list" then
      for _, file_list in ipairs(comp_lists) do
        for _, comp_struct in ipairs(file_list) do
          local f = comp_struct.comp.context
          if f and review.is_reviewed(view, f) then
            pcall(vim.api.nvim_buf_set_extmark, buf, ns, comp_struct.comp.lstart, 0, {
              virt_text = { { "✓ ", "DiagnosticOk" } },
              virt_text_pos = "inline",
            })
          end
        end
      end
    else
      for _, comp_struct in ipairs(comp_lists) do
        if comp_struct.comp then
          comp_struct.comp:deep_some(function(cur)
            local f = cur.context
            if f and review.is_reviewed(view, f) then
              pcall(vim.api.nvim_buf_set_extmark, buf, ns, cur.lstart, 0, {
                virt_text = { { "✓ ", "DiagnosticOk" } },
                virt_text_pos = "inline",
              })
            end
            return false
          end)
        end
      end
    end

    if vim.api.nvim_buf_line_count(buf) > 0 then
      local reviewed, total, validating = review.progress(view)
      local label = (" Review %d/%d%s "):format(reviewed, total, validating and " · checking" or "")
      pcall(vim.api.nvim_buf_set_extmark, buf, ns, 0, 0, {
        virt_text = { { label, validating and "Comment" or "DiffviewFilePanelCounter" } },
        virt_text_pos = "right_align",
      })
    end

    is_updating = false
  end

  local function select_review_file(view, file, focus)
    if not file then return end
    review.remember(view, file)
    if focus == nil then focus = true end
    view:set_file(file, focus, true)
  end

  local function toggle_viewed()
    local lib_ok, lib = pcall(require, "diffview.lib")
    if not lib_ok then return end
    local view = lib.get_current_view()
    if not view then return end

    local file = view:infer_cur_file()
    if not file then return end
    local keep_panel_focus = view.panel and view.panel:is_focused() or false

    review.toggle(view, file, function(reviewed, error)
      if error then
        utils.notify("diffview_action_failed", error)
        return
      end
      update_review_extmarks(view)
      if reviewed then
        select_review_file(view, review.next_unreviewed(view, file), not keep_panel_focus)
      else
        review.remember(view, file)
      end
    end)
  end

  local function select_unreviewed()
    local lib_ok, lib = pcall(require, "diffview.lib")
    if not lib_ok then return end
    local view = lib.get_current_view()
    if not review.supports(view) then return end
    local choices = review.unreviewed(view)
    if #choices == 0 then
      local count, total = review.progress(view)
      utils.notify("diffview_review_complete", ("%d/%d files"):format(count, total))
      return
    end
    vim.ui.select(choices, {
      prompt = "Unreviewed files:",
      format_item = function(file)
        local kind = file.kind and file.kind ~= "working" and (" [" .. file.kind .. "]") or ""
        return file.path .. kind
      end,
    }, function(file) select_review_file(view, file) end)
  end

  local function resume_review()
    local lib_ok, lib = pcall(require, "diffview.lib")
    if not lib_ok then return end
    local view = lib.get_current_view()
    if not review.supports(view) then return end
    local file = review.resume_file(view)
    if not file then file = review.unreviewed(view)[1] end
    if not file then
      utils.notify("diffview_review_complete")
      return
    end
    select_review_file(view, file)
  end

  local file_kind_labels = {
    conflicting = "Conflicting",
    working = "Working tree",
    staged = "Staged",
  }

  local function show_file_details()
    local lib_ok, lib = pcall(require, "diffview.lib")
    if not lib_ok then return end

    local view = lib.get_current_view()
    if not view or not view.panel or not view.panel:is_focused() then return end

    local item = view.panel:get_item_at_cursor()
    local path = item and (item.path or item.basename or item.name)
    if not path or path == "" then return end

    local lines = { "Path: " .. path }
    if type(item.collapsed) == "boolean" then lines[#lines + 1] = "Type: Directory" end

    local kind = file_kind_labels[item.kind]
    if kind then lines[#lines + 1] = "Git section: " .. kind end
    if item.status and vim.trim(item.status) ~= "" then lines[#lines + 1] = "Git status: " .. item.status end

    if item.kind == "conflicting" and type(item.collapsed) ~= "boolean" then
      local conflicts = item.stats and item.stats.conflicts
      if type(conflicts) ~= "number" then
        lines[#lines + 1] = "Conflict markers: not checked yet"
      elseif conflicts == 0 then
        lines[#lines + 1] = "Conflict markers: resolved ✓"
      else
        lines[#lines + 1] = ("Conflict markers: %d remaining"):format(conflicts)
      end
    end

    require("core.hover").open_floating_preview(lines, "text", {
      border = "rounded",
      close_events = { "CursorMoved", "CursorMovedI", "BufHidden", "InsertCharPre" },
      focusable = false,
      title = " File Details ",
      wrap = true,
    })
  end

  local function copy_file_path()
    local lib_ok, lib = pcall(require, "diffview.lib")
    if not lib_ok then return end

    local view = lib.get_current_view()
    if not view or not view.panel or not view.panel:is_focused() then return end

    local item = view.panel:get_item_at_cursor()
    if not item or not item.absolute_path then return end

    local repo_root = item.adapter and item.adapter.ctx and item.adapter.ctx.toplevel
    require("core.files").copy_relative_path(item.absolute_path, repo_root)
  end

  diffview.setup({
    enhanced_diff_hl = true,
    use_icons = false,

    view = {
      default = {
        disable_diagnostics = false,
      },
      merge_tool = {
        disable_diagnostics = false,
      },
    },

    keymaps = {
      -- File panel (left side): navigate with j/k, enter with l/<CR>, jump with gf
      file_panel = {
        { "n", "K", show_file_details, { desc = "Show file details" } },
        { "n", "<leader>yp", copy_file_path, { desc = "Copy relative file path" } },
        {
          "n",
          "gf",
          function()
            local ok, err = pcall(function()
              actions.select_entry() -- enter the file (same as l/<CR>): shows diff + updates state
              navigation.goto_file_edit() -- open in this view's parent workspace
            end)
            if not ok and err then notify_action_error(err) end
          end,
          { desc = "Enter file and open for editing" },
        },
        { "n", "<C-d>", actions.scroll_view(0.25), { desc = "Scroll the diff view down" } },
        { "n", "<C-u>", actions.scroll_view(-0.25), { desc = "Scroll the diff view up" } },
        { "n", "v", toggle_viewed, { desc = "Toggle file reviewed status" } },
        { "n", "<M-u>", select_unreviewed, { desc = "Select unreviewed file" } },
        { "n", "<M-r>", resume_review, { desc = "Resume code review" } },
      },
      -- Diff buffers: open file in the pre-diffview editing window
      view = {
        {
          "n",
          "gf",
          function()
            local ok, err = pcall(navigation.goto_file_edit)
            if not ok and err then notify_action_error(err) end
          end,
          { desc = "Open file for editing (pre-diffview window)" },
        },
        { "n", "<leader>v", toggle_viewed, { desc = "Toggle file reviewed status" } },
        { "n", "<M-u>", select_unreviewed, { desc = "Select unreviewed file" } },
        { "n", "<M-r>", resume_review, { desc = "Resume code review" } },
      },
      -- File history panel
      file_history_panel = {
        {
          "n",
          "gf",
          function()
            local ok, err = pcall(navigation.goto_file_edit)
            if not ok and err then notify_action_error(err) end
          end,
          { desc = "Open file for editing" },
        },
        { "n", "<C-d>", actions.scroll_view(0.25), { desc = "Scroll the diff view down" } },
        { "n", "<C-u>", actions.scroll_view(-0.25), { desc = "Scroll the diff view up" } },
      },
    },

    hooks = {
      view_opened = function(view)
        require("plugins.diffview.progress").attach(view)
        local tabs = require("core.workspace_tabs")
        if not tabs.is_transient(view.tabpage) then
          local lib_ok, lib = pcall(require, "diffview.lib")
          local parent = lib_ok and lib.get_prev_non_view_tabpage() or nil
          if parent then tabs.register_transient(view.tabpage, parent, "diffview") end
        end
        view_tabs.touch(view.tabpage)
        review.attach(view, function()
          vim.schedule(function()
            if review.supports(view) then pcall(update_review_extmarks, view) end
          end)
        end)
      end,
      view_leave = function(view)
        if review.supports(view) then review.remember(view, view:infer_cur_file()) end
      end,
      view_enter = function(view)
        view_tabs.touch(view.tabpage)
        if review.supports(view) then review.refresh(view) end
      end,
      view_closed = function(view)
        require("plugins.diffview.review_highlights").stop(view)
        if review.supports(view) then
          review.remember(view, view:infer_cur_file())
          review.detach(view)
        end
      end,
      view_post_layout = function(view)
        if review.supports(view) then pcall(update_review_extmarks, view) end
      end,
      diff_buf_win_enter = function(_, winid)
        -- Diffview reapplies its file window options whenever the selected file
        -- changes. Disable folding after that step so every diff opens as a
        -- full file, including already-loaded buffers and line history views.
        vim.wo[winid].foldenable = false
      end,
    },
  })

  -- Smart quit: when :q would leave only diffview tab(s), close diffview first so
  -- :q exits Neovim naturally without switching to the diffview tab.
  local _smart_quit_active = false
  vim.api.nvim_create_autocmd("QuitPre", {
    desc = "Close diffview when :q would leave only diffview tabs",
    callback = function()
      if _smart_quit_active then return end

      local tabpages = vim.api.nvim_list_tabpages()
      if #tabpages <= 1 then return end

      -- Skip when quitting from inside a diffview window
      local cur_tabpage = vim.api.nvim_get_current_tabpage()
      for _, win in ipairs(vim.api.nvim_tabpage_list_wins(cur_tabpage)) do
        if vim.bo[vim.api.nvim_win_get_buf(win)].filetype:match("^Diffview") then return end
      end

      -- Check if every other tab is diffview-only
      for _, tabpage in ipairs(tabpages) do
        if tabpage == cur_tabpage then goto continue end
        local tab_is_diffview = false
        for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tabpage)) do
          if vim.bo[vim.api.nvim_win_get_buf(win)].filetype:match("^Diffview") then
            tab_is_diffview = true
            break
          end
        end
        if not tab_is_diffview then return end
        ::continue::
      end

      -- Force-close all windows in every diffview tab without switching to them.
      -- DiffviewClose causes a flash because it navigates to the tab internally.
      -- nvim_win_close(win, true) closes windows in any tab without changing focus.
      _smart_quit_active = true
      for _, tabpage in ipairs(tabpages) do
        if tabpage == cur_tabpage then goto close_continue end
        local is_diffview_tab = false
        for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tabpage)) do
          if vim.bo[vim.api.nvim_win_get_buf(win)].filetype:match("^Diffview") then
            is_diffview_tab = true
            break
          end
        end
        if is_diffview_tab then
          for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tabpage)) do
            pcall(vim.api.nvim_win_close, win, true)
          end
        end
        ::close_continue::
      end
      _smart_quit_active = false
    end,
  })
end
