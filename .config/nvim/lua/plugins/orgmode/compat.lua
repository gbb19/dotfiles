-- Small compatibility fixes for the pinned Orgmode release.
--
-- An empty vim.ui.input result can reach Orgmode's refile parser as nil and
-- become an unhandled Promise rejection. Keep cancellation user-friendly.

local M = {}
local installed = false

function M.setup()
  if installed then return end
  installed = true

  local Capture = require("orgmode.capture")
  local Agenda = require("orgmode.agenda")
  local Input = require("orgmode.ui.input")
  local utils = require("orgmode.utils")
  local Promise = require("orgmode.utils.promise")
  local OrgMappings = require("orgmode.org.mappings")

  local function with_refreshed_files(files, callback)
    local ok, promise = pcall(files.load, files, true)
    if not ok or not promise or type(promise.next) ~= "function" then
      if not ok then utils.echo_warning("Could not refresh Org files: " .. tostring(promise)) end
      return callback()
    end
    return promise:next(callback, function(err)
      utils.echo_warning("Could not refresh Org files: " .. tostring(err))
      return callback()
    end)
  end

  local original_get_destination = Capture.get_destination
  Capture.get_destination = function(self)
    local bufnr = vim.api.nvim_get_current_buf()
    return with_refreshed_files(self.files, function()
      if not vim.api.nvim_buf_is_valid(bufnr) or vim.api.nvim_get_current_buf() ~= bufnr then
        utils.echo_warning("Org action canceled because the active buffer changed")
        return Promise.resolve(false)
      end
      -- The pinned implementation handles nil cancellation but not an empty
      -- vim.ui.input result. Normalize only this call without copying the
      -- plugin's complete destination parser into the config.
      local original_open = Input.open
      Input.open = function(...)
        return original_open(...):next(function(value)
          if type(value) == "string" and vim.trim(value) == "" then return nil end
          return value
        end)
      end

      local ok, result = pcall(original_get_destination, self)
      Input.open = original_open
      if not ok then error(result) end
      return result
    end)
  end

  local original_refile = Capture.refile_headline_to_destination
  Capture.refile_headline_to_destination = function(self)
    local ok, headline = pcall(self.files.get_closest_headline, self.files)
    if not ok or not headline then
      utils.echo_warning("No Org headline under the cursor")
      return Promise.resolve(false)
    end
    return original_refile(self)
  end

  -- Keep tag completion current when a new Org file was created after
  -- startup, matching the refresh behavior used by agenda and refile.
  local original_set_tags = OrgMappings.set_tags
  OrgMappings.set_tags = function(self, tags)
    if tags == nil then
      local bufnr = vim.api.nvim_get_current_buf()
      return with_refreshed_files(self.files, function()
        if not vim.api.nvim_buf_is_valid(bufnr) or vim.api.nvim_get_current_buf() ~= bufnr then
          utils.echo_warning("Org action canceled because the active buffer changed")
          return Promise.resolve(false)
        end
        return original_set_tags(self)
      end)
    end
    return original_set_tags(self, tags)
  end

  -- Agenda <CR> normally edits the source headline in the current tab. Keep
  -- configured personal notes inside the dedicated Org tab instead, reusing
  -- it when it already exists so agenda navigation never creates duplicates
  -- or leaks Org buffers into the project bufferline.
  local original_switch_to_item = Agenda.switch_to_item
  Agenda.switch_to_item = function(self)
    local headline = self:get_headline_at_cursor()
    local filename = headline and headline.file and headline.file.filename
    if type(filename) == "string" and filename ~= "" then
      -- workspace.lua is loaded by init.lua before Orgmode itself. Reading it
      -- from package.loaded avoids introducing a module dependency cycle.
      local workspace = package.loaded["plugins.orgmode.workspace"]
      if workspace then
        vim.cmd([[normal! m']])
        local opened = workspace.open_file(filename)
        if opened then
          vim.fn.cursor({ headline:get_range().start_line, 1 })
          vim.cmd([[normal! zv]])
          return
        end
      end
    end
    return original_switch_to_item(self)
  end
end

return M
