local M = {}
local util = require("lspconfig.util")

local root_files = {
  "tailwind.config.js",
  "tailwind.config.cjs",
  "tailwind.config.mjs",
  "tailwind.config.ts",
  "postcss.config.js",
  "postcss.config.cjs",
  "postcss.config.mjs",
  "postcss.config.ts",
  "theme/static_src/tailwind.config.js",
  "theme/static_src/tailwind.config.cjs",
  "theme/static_src/tailwind.config.mjs",
  "theme/static_src/tailwind.config.ts",
  "theme/static_src/postcss.config.js",
  ".git",
}

function M.root_dir(bufnr, on_dir)
  local fname = vim.api.nvim_buf_get_name(bufnr)

  -- Diffview preserves the original filetype on revision/index buffers. The
  -- upstream Tailwind resolver otherwise treats their diffview:// URI as a
  -- filesystem path and turns a missing marker into ".", producing file://.
  if fname == "" or fname:match("^%a[%w+.-]*://") then return end

  local markers = util.insert_package_json(vim.deepcopy(root_files), "tailwindcss", fname)
  markers = util.root_markers_with_field(markers, { "mix.lock", "Gemfile.lock" }, "tailwind", fname)

  local marker = vim.fs.find(markers, { path = fname, upward = true })[1]
  if marker then on_dir(vim.fs.dirname(marker)) end
end

return M
