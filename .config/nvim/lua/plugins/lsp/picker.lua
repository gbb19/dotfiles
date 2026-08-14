local M = {}

local picker_format = require("plugins.snacks.format")
local picker_layout = require("plugins.snacks.layout")

local function location_opts()
  return {
    format = picker_format.fixed_location_file,
    layout = picker_layout.wide(),
  }
end

function M.definitions()
  return Snacks.picker.lsp_definitions(location_opts())
end

function M.references()
  return Snacks.picker.lsp_references(location_opts())
end

function M.implementations()
  return Snacks.picker.lsp_implementations(location_opts())
end

function M.qflist()
  return Snacks.picker.qflist(location_opts())
end

M._test = { location_opts = location_opts }

return M
