-- Proactively warm SQL completion caches whenever a connection becomes active.

local M = {}
local request_generations = {}
local progress_records = {}

local function finish_progress(record, message)
  if not record or record.done then return end
  record.done = true
  if record.handle then
    pcall(function() record.handle:report({ message = message }) end)
    pcall(function() record.handle:finish() end)
  end
  if progress_records[record.bufnr] == record then progress_records[record.bufnr] = nil end
end

local function start_progress(db_url, bufnr, request_generation)
  finish_progress(progress_records[bufnr], "Cancelled")

  local record = {
    bufnr = bufnr,
    request_generation = request_generation,
    done = false,
  }
  local ok, progress = pcall(require, "fidget.progress")
  if ok and progress.handle and type(progress.handle.create) == "function" then
    local profile = vim.b[bufnr].db_profile
    local label = type(profile) == "string" and profile ~= "" and profile
      or require("plugins.database.shared").get_service_name(db_url, profile)
    record.handle = progress.handle.create({
      title = ("DB [%s]"):format(label),
      message = "Fetching schema metadata...",
      lsp_client = { name = "Database" },
    })
  end
  progress_records[bufnr] = record
  return record
end

local function next_request(bufnr)
  local generation = (request_generations[bufnr] or 0) + 1
  request_generations[bufnr] = generation
  return generation
end

local function connection_url(bufnr)
  local value = vim.b[bufnr].db
  if type(value) == "table" then value = value.url or value[1] end
  return type(value) == "string" and value or nil
end

local function request_is_current(bufnr, db_url, connection_generation, request_generation)
  return vim.api.nvim_buf_is_valid(bufnr)
    and connection_url(bufnr) == db_url
    and tonumber(vim.b[bufnr].db_connection_generation) == connection_generation
    and request_generations[bufnr] == request_generation
end

function M.prefetch(db_url, bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if type(db_url) ~= "string" or db_url == "" or not vim.api.nvim_buf_is_valid(bufnr) then return end
  if connection_url(bufnr) ~= db_url then return end

  local request_generation = next_request(bufnr)
  local connection_generation = tonumber(vim.b[bufnr].db_connection_generation) or 0
  vim.b[bufnr].db_metadata_status = "loading"
  vim.b[bufnr].db_metadata_error = nil
  local progress = start_progress(db_url, bufnr, request_generation)

  require("plugins.database.shared").fetch_metadata_async(db_url, bufnr, function(metadata, result)
    if not request_is_current(bufnr, db_url, connection_generation, request_generation) then return end
    if not metadata then
      vim.b[bufnr].db_metadata_status = "failed"
      result = result or {}
      local detail = result.timed_out and "Metadata prefetch timed out after 30 seconds"
        or vim.trim(result.stderr or "Metadata prefetch failed")
      vim.b[bufnr].db_metadata_error = require("plugins.database.uri").redact(detail, db_url)
      finish_progress(progress, result.timed_out and "Timed out" or "Metadata fetch failed")
      return
    end

    require("plugins.database.tables").prime_cache(db_url, metadata.tables or {})
    require("plugins.database.columns").prime_cache(db_url, metadata.columns or {})
    vim.b[bufnr].db_metadata_status = "ready"
    vim.b[bufnr].db_metadata_error = nil
    vim.b[bufnr].db_metadata_table_count = #(metadata.tables or {})
    vim.b[bufnr].db_metadata_column_count = #(metadata.columns or {})
    finish_progress(
      progress,
      ("Ready: %d tables · %d columns"):format(
        vim.b[bufnr].db_metadata_table_count,
        vim.b[bufnr].db_metadata_column_count
      )
    )
    vim.api.nvim_exec_autocmds("User", {
      pattern = "DBMetadataReady",
      data = { bufnr = bufnr },
    })
  end)
end

function M.invalidate(bufnr)
  if type(bufnr) ~= "number" then return end
  next_request(bufnr)
  finish_progress(progress_records[bufnr], "Cancelled")
  require("plugins.database.jobs").kill_for_buf(bufnr, "metadata_prefetch")
  if vim.api.nvim_buf_is_valid(bufnr) then vim.b[bufnr].db_metadata_status = nil end
end

vim.api.nvim_create_autocmd("BufDelete", {
  group = vim.api.nvim_create_augroup("DatabaseMetadataProgress", { clear = true }),
  callback = function(args) M.invalidate(args.buf) end,
})

M._test = {
  progress_records = progress_records,
  request_is_current = request_is_current,
}

return M
