local M = {}
local pending

local function report(record, message)
  if not record or not record.handle then return end
  pcall(function() record.handle:report({ message = message }) end)
end

function M.finish(record, message)
  if not record or record.done then return end
  record.done = true
  if pending == record then pending = nil end
  if record.timer then pcall(vim.fn.timer_stop, record.timer) end
  if record.handle then
    pcall(function()
      record.handle:report({ message = message })
      record.handle:finish()
    end)
  end
end

function M.start()
  if pending then return pending end

  pcall(require, "plugins.fidget")
  local ok, fidget_progress = pcall(require, "fidget.progress")
  if not ok
    or not fidget_progress.handle
    or type(fidget_progress.handle.create) ~= "function"
  then
    return nil
  end

  local created, handle = pcall(fidget_progress.handle.create, {
    title = "Diffview",
    message = "Preparing Git diff...",
    lsp_client = { name = "Diffview" },
  })
  if not created then return nil end

  local record = { handle = handle, done = false }
  pending = record
  record.timer = vim.fn.timer_start(30000, function()
    vim.schedule(function() M.finish(record, "Still loading") end)
  end)
  vim.schedule(function() pcall(vim.cmd, "redraw") end)
  return pending
end

---Attach the progress lifecycle to the Diffview that is opening.
---@param view table
function M.attach(view)
  local record = pending
  if not record then return end
  pending = nil
  record.view = view
  report(record, "Reading changed files...")

  if view.emitter and type(view.emitter.once) == "function" then
    view.emitter:once("files_updated", function(_, files)
      local count
      if files and type(files.len) == "function" then
        local ok, value = pcall(files.len, files)
        if ok then count = value end
      end
      vim.schedule(function()
        M.finish(record, count and ("Ready · %d files"):format(count) or "Ready")
      end)
    end)
    view.emitter:once("view_closed", function()
      vim.schedule(function() M.finish(record, "Closed") end)
    end)
  else
    M.finish(record, "Ready")
  end
end

return M
