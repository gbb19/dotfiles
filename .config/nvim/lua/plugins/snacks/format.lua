-- Shared Snacks picker formatters.

local M = {}

local LOCATION_PATH_WIDTH = 56

---Keep file-location path columns stable across rows.
---
---Snacks normally resolves the filename flex field against the remaining row
---width. Since grep and LSP rows also contain a line and column suffix, that
---makes the same path truncate differently depending on the number of digits
---in the match location.
function M.fixed_location_file(item, picker)
  local line = Snacks.picker.format.file(item, picker)

  for _, part in ipairs(line) do
    if type(part) == "table" and part.resolve then
      local resolve = part.resolve
      part.resolve = function()
        -- Keep the location suffix directly next to the displayed path.
        return resolve(LOCATION_PATH_WIDTH)
      end
      break
    end
  end

  return line
end

M.fixed_grep_file = M.fixed_location_file

return M
