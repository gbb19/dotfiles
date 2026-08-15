-- Snacks entry point: package registration, setup, and domain orchestration.

vim.pack.add({ "https://github.com/folke/snacks.nvim" })
local cached_startup_time = nil
vim.api.nvim_create_autocmd("VimEnter", { once = true, callback = function()
  if _G.startup_start_time then cached_startup_time = (vim.uv.hrtime() - _G.startup_start_time) / 1e6 end
end })

local ok, snacks = pcall(require, "snacks")
if not ok then
  require("core.notify").notify("config_snacks_failed", tostring(snacks), { title = "Neovim config" })
  return
end

-- Snacks currently gives every dashboard instance the same augroup name and
-- clears that group when opening a new dashboard.  Older dashboard buffers
-- still have BufWipeout callbacks pointing at the cleared group, which makes
-- their eventual cleanup fail with E367.  Dashboard stores the numeric group
-- id, so unique names are transparent to the plugin and keep old instances'
-- callbacks valid.
if not vim.g.snacks_dashboard_unique_augroup then
  local create_augroup = vim.api.nvim_create_augroup
  local dashboard_group_id = 0
  vim.api.nvim_create_augroup = function(name, opts)
    if name == "snacks_dashboard" then
      dashboard_group_id = dashboard_group_id + 1
      name = ("snacks_dashboard_%d"):format(dashboard_group_id)
    end
    return create_augroup(name, opts)
  end
  vim.g.snacks_dashboard_unique_augroup = true
end

local picker_resume = require("plugins.snacks.resume")
local dashboard_git = require("plugins.snacks.dashboard_git")
local picker_files = require("plugins.snacks.files")
local picker_format = require("plugins.snacks.format")
local picker_layout = require("plugins.snacks.layout")
snacks.setup({
  bigfile = { enabled = true },
  dashboard = {
    enabled = true,
    preset = { keys = {
      { icon = " ", key = "f", desc = "Find File", action = ":lua Snacks.dashboard.pick('files')" },
      { icon = " ", key = "r", desc = "Recent Files", action = ":lua Snacks.dashboard.pick('recent')" },
      { icon = " ", key = "g", desc = "Find Text", action = ":lua Snacks.dashboard.pick('live_grep')" },
      {
        icon = " ",
        key = "s",
        desc = "Restore Workspace Session",
        action = function()
          require("core.workspace_session").restore()
        end,
      },
      { icon = " ", key = "c", desc = "Config", action = ":lua Snacks.dashboard.pick('files', {cwd = vim.fn.stdpath('config')})" },
      { icon = " ", key = "q", desc = "Quit", action = ":qa" },
    } },
    sections = {
      { section = "header" },
      { icon = " ", title = "Keymaps", section = "keys", indent = 2, padding = 1 },
      { icon = " ", title = "Recent Files", section = "recent_files", indent = 2, padding = 1 },
      { icon = " ", title = "Projects", section = "projects", indent = 2, padding = 1 },
      dashboard_git.section,
      function()
        local version = vim.version()
        local stats = { string.format("⚡ Neovim v%d.%d.%d", version.major, version.minor, version.patch) }
        local duration = cached_startup_time
        if not duration and _G.startup_start_time then duration = (vim.uv.hrtime() - _G.startup_start_time) / 1e6 end
        if duration then table.insert(stats, string.format(" loaded in %.2fms", duration)) end
        return { align = "center", text = { { table.concat(stats), hl = "SnacksDashboardDesc" } } }
      end,
    },
  },
  input = { enabled = true },
  picker = {
    enabled = true, ui_select = true,
    layout = picker_layout.wide(),
    layouts = {
      wide_default = {
        layout = {
          box = "horizontal",
          width = 0.9,
          min_width = 140,
          height = 0.9,
          {
            box = "vertical",
            border = true,
            title = "{title} {live} {flags}",
            { win = "input", height = 1, border = "bottom" },
            { win = "list", border = "none" },
          },
          { win = "preview", title = "{preview}", border = true, width = 0.44 },
        },
      },
      wide_vertical = {
        layout = {
          backdrop = false,
          width = 0.65,
          min_width = 90,
          height = 0.9,
          min_height = 30,
          box = "vertical",
          border = true,
          title = "{title} {live} {flags}",
          { win = "input", height = 1, border = "bottom" },
          { win = "list", border = "none" },
          { win = "preview", title = "{preview}", height = 0.4, border = "top" },
        },
      },
    },
    sources = {
      files = picker_files.source_config(),
      grep = { format = picker_format.fixed_grep_file },
    },
    win = { input = { keys = {
      ["<C-d>"] = { "preview_scroll_down", mode = { "i", "n" } },
      ["<C-u>"] = { "preview_scroll_up", mode = { "i", "n" } },
      ["<M-h>"] = { "preview_scroll_left", mode = { "i", "n" } },
      ["<M-l>"] = { "preview_scroll_right", mode = { "i", "n" } },
      ["<C-l>"] = { "clear_search", mode = { "i", "n" } },
    } } },
    actions = { clear_search = function(picker) picker.input:set("", "") end },
  },
  notifier = { enabled = true },
  indent = { enabled = true, char = "│", animate = { enabled = false }, scope = { enabled = true } },
  words = { enabled = true },
})
dashboard_git.setup()

local function ensure_unfixed_window()
  if vim.bo.filetype == "kulala_result" then
    local win = require("plugins.kulala.results").ensure_editor_window()
    if win then return win end
    require("core.notify").notify("kulala_result_locked", nil, { title = "Kulala Results", timeout = 1500 })
    return nil
  end
  if vim.wo.winfixbuf then
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
      if vim.api.nvim_win_is_valid(win) and not vim.wo[win].winfixbuf then
        vim.api.nvim_set_current_win(win)
        return win
      end
    end
    vim.wo.winfixbuf = false
  end
  return vim.api.nvim_get_current_win()
end

require("plugins.snacks.keymaps").setup({ ensure_unfixed_window = ensure_unfixed_window, picker_resume = picker_resume })
require("plugins.snacks.buffers").setup(ensure_unfixed_window)

return {}
