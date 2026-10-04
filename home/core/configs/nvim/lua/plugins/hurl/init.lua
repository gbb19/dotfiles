-- lua/plugins/hurl/init.lua
-- Hurl HTTP client & test tooling integration for Neovim.

local M = {}

function M.setup()
  require("plugins.hurl.buffers").setup()
  require("plugins.hurl.results").setup()
end

return setmetatable(M, {
  __index = function(_, key)
    if key == "runner" then
      return require("plugins.hurl.runner")
    elseif key == "environment" then
      return require("plugins.hurl.environment")
    elseif key == "results" then
      return require("plugins.hurl.results")
    elseif key == "statusline" then
      return require("plugins.hurl.statusline")
    elseif key == "hover" then
      return require("plugins.hurl.hover")
    elseif key == "graphql" then
      return require("plugins.hurl.graphql")
    end
  end,
})

