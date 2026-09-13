local M = {}

function M.open(theme)
  local preview = theme.begin_preview()
  local items = {}
  local names, current = theme.names(), theme.current().colorscheme
  -- Opening the picker should not immediately preview an unrelated first entry.
  table.sort(names, function(a, b)
    if a == current then return b ~= current end
    if b == current then return false end
    return a < b
  end)
  for _, name in ipairs(names) do
    items[#items + 1] = { text = name }
  end
  local ok, picker = pcall(function()
    return Snacks.picker({
      title = "Themes (Enter: save · Esc: restore)",
      items = items,
      format = "text",
      win = { input = { keys = { ["<Esc>"] = { "cancel", mode = { "n", "i" } } } } },
      preview = function(ctx)
        ctx.preview:set_lines({
          "-- " .. ctx.item.text,
          "-- Preview changes the entire UI; Enter saves globally.",
          'local message = "Hello, Neovim"',
          "local function greet(name)",
          '  print(message .. ", " .. name)',
          "  return true, 42",
          "end",
          'greet("theme")',
        })
        ctx.preview:highlight({ ft = "lua" })
      end,
      on_change = function(_, item)
        if item then preview.preview(item.text) end
      end,
      on_close = function() preview.cancel() end,
      confirm = function(p, item)
        if item and preview.confirm(item.text) then p:close() end
      end,
    })
  end)
  if not ok then
    preview.cancel()
    error(picker)
  end
  return picker
end

return M
