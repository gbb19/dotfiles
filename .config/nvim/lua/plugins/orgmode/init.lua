-- Orgmode integration. Loading is intentionally delegated to the idempotent
-- loader so this module can be required safely by file and action triggers.

local M = {}
local configured

local function org_root()
  local configured_root = vim.env.ORG_DIRECTORY
  local root = configured_root and configured_root ~= "" and configured_root or "~/org"
  return vim.fs.normalize(vim.fn.fnamemodify(root, ":p"))
end

---@return string
function M.directory()
  return org_root()
end

---@return string
function M.inbox()
  return vim.fs.joinpath(org_root(), "inbox.org")
end

---@return table|nil, string|nil
function M.setup()
  if configured then return configured, nil end

  vim.pack.add({ "https://github.com/nvim-orgmode/orgmode" })

  local ok, orgmode = pcall(require, "orgmode")
  if not ok then return nil, tostring(orgmode) end

  local setup_ok, setup_error = pcall(orgmode.setup, {
    org_agenda_files = vim.fs.joinpath(org_root(), "**/*.org"),
    org_default_notes_file = M.inbox(),
    org_log_into_drawer = "LOGBOOK",
    -- Keep project outlines dense while preserving explicit spacing in note
    -- bodies when the user adds it manually.
    org_blank_before_new_entry = {
      heading = false,
      plain_list_item = false,
    },
    mappings = {
      -- Make Insert-mode Enter follow Org's list/heading behavior. The
      -- explicit <leader><CR> mapping remains available for context actions.
      org_return_uses_meta_return = true,
      -- These actions are routed through the workspace-aware wrappers in
      -- plugins.orgmode.workspace before touching the external notes root.
      global = {
        org_agenda = false,
        org_capture = false,
      },
    },
    ui = {
      input = { use_vim_ui = true },
    },
    org_capture_templates = {
      t = {
        description = "Task",
        template = "* TODO %?\n%u",
      },
      n = {
        description = "Note",
        template = "* %?\n%u",
      },
    },
    org_custom_exports = {
      c = {
        label = "Copy Markdown to clipboard",
        action = function(exporter)
          return require("plugins.orgmode.clipboard").copy_pending(exporter)
        end,
      },
    },
  })
  if not setup_ok then return nil, tostring(setup_error) end

  require("plugins.orgmode.compat").setup()

  configured = orgmode
  return configured, nil
end

return M
