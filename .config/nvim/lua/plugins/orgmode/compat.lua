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
  local Input = require("orgmode.ui.input")
  local utils = require("orgmode.utils")
  local Promise = require("orgmode.utils.promise")
  local OrgMappings = require("orgmode.org.mappings")

  Capture.get_destination = function(self)
    -- A project file may have been created after Orgmode initialized. Refresh
    -- the configured glob before building the completion list so it becomes a
    -- valid refile destination immediately, without requiring a restart.
    pcall(self.files.load_sync, self.files, true, 20000)
    local valid_destinations = self:_get_autocompletion_files()

    return Input.open("Enter destination: ", "", function(arg_lead)
      return self:autocomplete_refile(arg_lead, valid_destinations)
    end):next(function(destination)
      if type(destination) ~= "string" or vim.trim(destination) == "" then
        utils.echo_info("Refiling canceled")
        return false
      end

      local path = destination:match("^.*%.org/?")
      if not path then
        utils.echo_error("Refiling canceled: choose a destination.org")
        return false
      end
      if not vim.endswith(path, "/") then path = path .. "/" end

      if not valid_destinations[path] then
        utils.echo_error(
          ('"%s" is not a file specified in the "org_agenda_files" setting. Refiling canceled.'):format(path)
        )
        return false
      end

      local destination_file = valid_destinations[path]
      local headline_title = destination:sub(#path + 1)
      if vim.trim(headline_title) == "" then
        return { file = destination_file }
      end

      local headlines = vim.tbl_filter(function(item)
        local pattern = "^" .. vim.pesc(headline_title:lower()) .. "$"
        return item:get_title():lower():match(pattern)
      end, destination_file:get_opened_unfinished_headlines())

      if not headlines[1] then
        utils.echo_error(
          ("'%s' is not a valid headline in '%s'. Refiling canceled."):format(
            headline_title,
            destination_file.filename
          )
        )
        return false
      end

      return { file = destination_file, headline = headlines[1] }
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
      pcall(self.files.load_sync, self.files, true, 20000)
    end
    return original_set_tags(self, tags)
  end

  -- Agenda <CR> normally edits the source headline in the current tab. Keep
  -- configured personal notes inside the dedicated Org tab instead, reusing
  -- it when it already exists so agenda navigation never creates duplicates
  -- or leaks Org buffers into the project bufferline.
  local original_goto_headline = utils.goto_headline
  utils.goto_headline = function(headline)
    local filename = headline and headline.file and headline.file.filename
    if type(filename) == "string" and filename ~= "" then
      -- workspace.lua is loaded by init.lua before Orgmode itself. Reading it
      -- from package.loaded avoids introducing a module dependency cycle.
      local workspace = package.loaded["plugins.orgmode.workspace"]
      if not workspace then return original_goto_headline(headline) end
      vim.cmd([[normal! m']])
      local opened = workspace.open_file(filename)
      if opened then
        vim.fn.cursor({ headline:get_range().start_line, 1 })
        vim.cmd([[normal! zv]])
        return
      end
    end
    return original_goto_headline(headline)
  end
end

return M
