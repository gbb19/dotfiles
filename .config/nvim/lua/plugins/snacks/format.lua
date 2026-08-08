-- Shared Snacks picker formatters.

local M = {}

local GREP_PATH_WIDTH = 56

---Keep the grep path column stable across rows.
---
---Snacks normally resolves the filename flex field against the remaining row
---width.  Since grep rows also contain a line and column suffix, that makes
---the same path truncate differently depending on the number of digits in the
---match location.
function M.fixed_grep_file(item, picker)
  local line = Snacks.picker.format.file(item, picker)

  for _, part in ipairs(line) do
    if type(part) == "table" and part.resolve then
      local resolve = part.resolve
      part.resolve = function()
        -- Keep the location suffix directly next to the displayed path.
        return resolve(GREP_PATH_WIDTH)
      end
      break
    end
  end

  return line
end

return M
