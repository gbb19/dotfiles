local M = {}

function M.file(ctx)
  local highlights = package.loaded["plugins.diffview.review_highlights"]
  if highlights then highlights.clear_preview(ctx.buf) end
  local result = require("snacks.picker.preview").file(ctx)
  if not highlights or result == false or vim.bo[ctx.buf].buftype ~= "" then return result end

  -- Loaded source buffers already participate in the normal review lifecycle.
  if ctx.item.buf == ctx.buf then
    highlights.update_buffer(ctx.buf)
    return result
  end
  local path = Snacks.picker.util.path(ctx.item)
  if not path then return result end
  local bufnr, item = ctx.buf, ctx.item
  local tick = vim.api.nvim_buf_get_changedtick(bufnr)
  highlights.preview(
    bufnr,
    path,
    function()
      return not ctx.picker.closed
        and ctx.preview.item == item
        and ctx.preview.win:valid()
        and ctx.preview.win.buf == bufnr
        and vim.api.nvim_buf_is_valid(bufnr)
        and vim.api.nvim_buf_get_changedtick(bufnr) == tick
    end
  )
  return result
end

function M.configure(opts)
  -- Preserve dedicated Git, directory, and other custom previewers.
  if opts.multi or (opts.preview ~= nil and opts.preview ~= "file") then return end
  opts.preview = M.file
  local on_close = opts.on_close
  opts.on_close = function(picker)
    local highlights = package.loaded["plugins.diffview.review_highlights"]
    if highlights and picker.preview then highlights.clear_preview(picker.preview.win.scratch_buf) end
    if on_close then on_close(picker) end
  end
end

return M
