-- Pinned-first, MRU-sorted buffer picker.

local M = {}
local pins = require("plugins.bufferline.pins")
local git_repo = require("core.git.repo")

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

local function collect_items()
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
      local buffer_path = vim.api.nvim_buf_get_name(bufnr)
      local name = buffer_path ~= "" and buffer_path or "[Scratch]"
      local info = vim.fn.getbufinfo(bufnr)[1] or {}
      local mark = vim.api.nvim_buf_get_mark(bufnr, '"')
      items[#items + 1] = {
        buf = bufnr,
        name = name,
        file = name,
        git_file = buffer_path ~= "" and buffer_path or nil,
        is_pinned = pins.is_pinned(bufnr),
        modified = info.changed == 1,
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
  return items
end

local function apply_git_status(items, workspace_root, statuses)
  statuses = statuses or {}
  for _, item in ipairs(items) do
    local relative = item.git_file and vim.fs.relpath(workspace_root, vim.fs.normalize(item.git_file)) or nil
    if relative and relative ~= ".." and not relative:match("^%.%.[/\\]") then
      if vim.fn.has("win32") == 1 then relative = relative:gsub("\\", "/") end
      item.status = statuses[relative]
    end
  end
end

local function format_buffer(item, picker)
  local ret = {
    { item.is_pinned and "[P] " or "    ", "SnacksPickerLabel" },
    { item.modified and "[+] " or "    ", "SnacksPickerBufFlags" },
  }
  if item.status then
    vim.list_extend(ret, Snacks.picker.format.git_status(item, picker))
  else
    ret[#ret + 1] = { "   " }
    vim.list_extend(ret, Snacks.picker.format.filename(item, picker))
  end
  return ret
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
        local items = collect_items()
        if require("core.workspace_security").is_safe() then return ctx.filter:filter(items) end

        return function(cb)
          local statuses
          local completed = false
          local cancel = git_repo.status_async(workspace_root, function(result)
            statuses = result
            completed = true
            ctx.async:resume()
          end)
          ctx.async:on("abort", cancel)
          if not completed then ctx.async:suspend() end
          if ctx.async:aborted() or ctx.picker.closed then return end

          apply_git_status(items, workspace_root, statuses)
          for _, item in ipairs(ctx.filter:filter(items)) do
            cb(item)
          end
        end
      end,
      format = format_buffer,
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

M._test = {
  apply_git_status = apply_git_status,
  format_buffer = format_buffer,
}

return M
