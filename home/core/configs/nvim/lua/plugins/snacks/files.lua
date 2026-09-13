-- File and colorscheme picker entry points.

local M = {}

local function source_config(is_windows, executable)
  if not is_windows then return {} end
  if executable("fd") == 1 or executable("fdfind") == 1 then return { cmd = "fd" } end

  -- Snacks' final auto-detected fallback is a POSIX `find` invocation. Native
  -- Windows also provides find.exe, but it is a text-search utility and cannot
  -- accept those arguments. Force the rg source even when it is missing so the
  -- picker reports the actual dependency instead of executing find.exe.
  return { cmd = "rg" }
end

--- Return platform-aware options for the Snacks files source.
--- @return table
function M.source_config() return source_config(vim.fn.has("win32") == 1, vim.fn.executable) end

--- Register file-related Snacks picker mappings.
--- @param opts { ensure_unfixed_window: function, picker_resume: table }
function M.setup(opts)
  vim.keymap.set("n", "<leader>ff", function()
    if not opts.ensure_unfixed_window() then return end
    if vim.v.count == 0 and opts.picker_resume.has("files") then
      opts.picker_resume.resume("files")
    else
      local cwd = vim.fn.fnamemodify(vim.fn.getcwd(), ":p:~"):gsub("/+$", "")
      opts.picker_resume.open("files", Snacks.picker.files, {
        title = "Files (" .. cwd .. ")",
        cache_items = false,
      })
    end
  end, { desc = "Find Files (Resume; [count]=new search)" })

  vim.keymap.set("n", "<leader>fF", function()
    if not opts.ensure_unfixed_window() then return end
    local cwd = vim.fn.fnamemodify(vim.fn.getcwd(), ":p:~"):gsub("/+$", "")
    opts.picker_resume.open("files", Snacks.picker.files, {
      title = "Files (" .. cwd .. ")",
      cache_items = false,
    })
  end, { desc = "Find Files (Fresh Search)" })

  vim.keymap.set("n", "<leader>ft", function()
    if not opts.ensure_unfixed_window() then return end
    require("core.theme").picker()
  end, { desc = "Select Colorscheme / Themes" })
end

M._test = { source_config = source_config }

return M
