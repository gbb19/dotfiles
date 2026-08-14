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
        -- Keep the location suffix directly next to the displayed path. Leave
        -- resolution deferred so Snacks can shift all following extmarks by
        -- the resolved filename width.
        return resolve(LOCATION_PATH_WIDTH)
      end
      break
    end
  end

  -- Grep already supplies per-character `positions`. LSP and quickfix
  -- locations instead supply a source range, so highlight that range in the
  -- result row while Snacks' file preview highlights the same `end_pos` there.
  if item.line and item.pos and item.end_pos and not item.positions then
    local total_width = Snacks.picker.highlight.offset(line)
    local line_offset = math.max(total_width - #item.line - 1, 0)
    local start_col = math.min(math.max(item.pos[2] or 0, 0), #item.line)
    local end_col = item.end_pos[1] == item.pos[1] and item.end_pos[2] or #item.line
    end_col = math.min(math.max(end_col or start_col, start_col), #item.line)
    if end_col > start_col then
      line[#line + 1] = {
        col = line_offset + start_col,
        end_col = line_offset + end_col,
        hl_group = "SnacksPickerMatch",
        priority = 210,
      }
    end
  end

  return line
end

M.fixed_grep_file = M.fixed_location_file

return M
