local M = {}

local function path_separator(directory_separator)
  return directory_separator == "\\" and ";" or ":"
end

--- Prepend a directory to PATH using the host platform's list separator.
--- @param entry string
--- @param current string|nil
--- @param directory_separator? string
--- @return string
function M.prepend(entry, current, directory_separator)
  if not current or current == "" then return entry end
  local separator = path_separator(directory_separator or package.config:sub(1, 1))
  return entry .. separator .. current
end

function M.with_mason_bin(current)
  local mason_bin = vim.fs.joinpath(vim.fn.stdpath("data"), "mason", "bin")
  return M.prepend(mason_bin, current)
end

return M
