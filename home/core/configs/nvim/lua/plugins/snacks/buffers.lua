-- Pinned-first, MRU-sorted buffer picker.

local M = {}
local pins = require("plugins.bufferline.pins")

local function bufferline_positions()
  -- The public list is populated while rendering and already includes group
  -- ordering (pinned first) plus any manual Bufferline moves.
  if type(_G.nvim_bufferline) == "function" then pcall(_G.nvim_bufferline) end
  local ok, bufferline = pcall(require, "bufferline")
  if not ok or type(bufferline.get_elements) ~= "function" then return {} end
  local positions = {}
  for index, element in ipairs(bufferline.get_elements().elements or {}) do
    positions[element.id] = index
  end
  return positions
end

local function quick_confirm(view)
  return function(picker)
    picker.list:view(view)
    picker:action("confirm")
  end
end

function M.setup(ensure_unfixed_window)
  vim.keymap.set("n", "<leader>fb", function()
    if not ensure_unfixed_window() then return end
    local workspace_root = require("core.workspace_tabs").root()
    Snacks.picker({
      source = "buffers",
      title = "Buffers",
      -- Keep path context stable even for buffers that have never been
      -- visited. Otherwise Snacks may later discover the Git root and change
      -- `flake.nix` into the special `⋮dotfiles/flake.nix` representation.
      cwd = workspace_root,
      finder = function(_, ctx)
        local current, alternate = vim.api.nvim_get_current_buf(), vim.fn.bufnr("#")
        local positions = bufferline_positions()
        local items = {}
        for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
          local filetype = vim.api.nvim_buf_is_valid(bufnr) and vim.bo[bufnr].filetype or ""
          if
            vim.api.nvim_buf_is_valid(bufnr)
            and vim.bo[bufnr].buflisted
            and require("core.workspace_tabs").buffer_belongs(bufnr)
            and filetype ~= "database_result"
            and filetype ~= "kulala_result"
          then
            local name = vim.api.nvim_buf_get_name(bufnr)
            if name == "" then name = "[Scratch]" end
            local info = vim.fn.getbufinfo(bufnr)[1] or {}
            local mark = vim.api.nvim_buf_get_mark(bufnr, '"')
            local flags = {
              bufnr == current and "%" or (bufnr == alternate and "#" or ""),
              info.hidden == 1 and "h" or (#(info.windows or {}) > 0) and "a" or "",
              vim.bo[bufnr].readonly and "=" or "",
              info.changed == 1 and "+" or "",
            }
            items[#items + 1] = {
              buf = bufnr,
              name = name,
              file = name,
              is_pinned = pins.is_pinned(bufnr),
              info = info,
              lastused = info.lastused or 0,
              flags = table.concat(flags),
              buftype = vim.bo[bufnr].buftype,
              filetype = vim.bo[bufnr].filetype,
              pos = mark[1] ~= 0 and mark or { (info.lnum or 0) > 0 and info.lnum or 1, 0 },
            }
            items[#items].text = Snacks.picker.util.text(items[#items], { "buf", "name", "filetype", "buftype" })
          end
        end
        table.sort(items, function(a, b)
          local a_position, b_position = positions[a.buf], positions[b.buf]
          if a_position and b_position then return a_position < b_position end
          if a_position ~= nil then return true end
          if b_position ~= nil then return false end
          return a.buf < b.buf
        end)
        return ctx.filter:filter(items)
      end,
      format = function(item, picker)
        local ret = { { item.is_pinned and "[P] " or "    ", "SnacksPickerLabel" } }
        vim.list_extend(ret, Snacks.picker.format.filename(item, picker))
        return ret
      end,
      win = {
        input = {
          keys = {
            ["<A-1>"] = { quick_confirm(1), mode = { "i", "n" } },
            ["<A-2>"] = { quick_confirm(2), mode = { "i", "n" } },
            ["<A-3>"] = { quick_confirm(3), mode = { "i", "n" } },
            ["<A-4>"] = { quick_confirm(4), mode = { "i", "n" } },
            ["<A-5>"] = { quick_confirm(5), mode = { "i", "n" } },
            ["<A-6>"] = { quick_confirm(6), mode = { "i", "n" } },
            ["<A-7>"] = { quick_confirm(7), mode = { "i", "n" } },
            ["<A-8>"] = { quick_confirm(8), mode = { "i", "n" } },
            ["<A-9>"] = { quick_confirm(9), mode = { "i", "n" } },
            ["1"] = { quick_confirm(1), mode = "n" },
            ["2"] = { quick_confirm(2), mode = "n" },
            ["3"] = { quick_confirm(3), mode = "n" },
            ["4"] = { quick_confirm(4), mode = "n" },
            ["5"] = { quick_confirm(5), mode = "n" },
            ["6"] = { quick_confirm(6), mode = "n" },
            ["7"] = { quick_confirm(7), mode = "n" },
            ["8"] = { quick_confirm(8), mode = "n" },
            ["9"] = { quick_confirm(9), mode = "n" },
          },
        },
      },
    })
  end, { desc = "Find Buffers (Bufferline Order)" })
end

return M
