-- Bounded, cancellable execution for database CLI processes.

local M = {}
local jobs = require("plugins.database.jobs")
local CANCEL_GRACE_MS = 1000

local function positive_number(value, fallback)
  value = tonumber(value)
  return value and value > 0 and value or fallback
end

function M.max_output_bytes() return positive_number(vim.g.database_max_output_bytes, 8 * 1024 * 1024) end

local function join_chunks(chunks, fallback)
  if #chunks > 0 then return table.concat(chunks) end
  return fallback or ""
end

---@param spec { cmd: string[], env?: table, cleanup?: function, db_url?: string }
---@param opts? { bufnr?: integer, scope?: string, stdin?: string, max_output_bytes?: integer, timeout_ms?: integer, on_start?: function }
---@param callback fun(result: table)
---@return table|nil
function M.run(spec, opts, callback)
  opts = opts or {}
  local cmd = spec and spec.cmd
  if type(cmd) ~= "table" or type(cmd[1]) ~= "string" then
    if spec and spec.cleanup then spec.cleanup() end
    callback({ code = -1, stderr = "Invalid database process specification" })
    return nil
  end
  if vim.fn.executable(cmd[1]) ~= 1 then
    if spec.cleanup then spec.cleanup() end
    require("core.notify").notify("db_executable_missing", cmd[1])
    callback({ code = -1, stderr = ("%s is not installed"):format(cmd[1]), missing = true })
    return nil
  end

  local bufnr = opts.bufnr or vim.api.nvim_get_current_buf()
  local scope = opts.scope or "query"
  local interactive_scopes = { "query", "export", "explain" }
  local is_interactive = scope == "query" or scope == "export" or scope == "explain"
  local per_buffer_limit = positive_number(vim.g.database_max_concurrent_per_buffer, 3)
  local global_limit = positive_number(vim.g.database_max_concurrent, 6)
  local at_limit = is_interactive
    and (
      jobs.count_all(interactive_scopes) >= global_limit
      or (jobs.count(bufnr, "query") + jobs.count(bufnr, "export") + jobs.count(bufnr, "explain") >= per_buffer_limit)
    )
  local export_busy = scope == "export" and jobs.has_for_buf(bufnr, { "export" })
  if at_limit or export_busy then
    if spec.cleanup then spec.cleanup() end
    require("core.notify").notify(at_limit and "db_query_limit" or "db_export_running")
    callback({ code = -1, stderr = "Database process concurrency limit reached", busy = true })
    return nil
  end
  if scope == "metadata" and jobs.count(bufnr, scope) >= 4 then
    if spec.cleanup then spec.cleanup() end
    callback({ code = -1, stderr = "Too many database metadata processes", busy = true })
    return nil
  end
  -- A picker is a direct user action and must not be starved by background
  -- completion/hover metadata. Keep a separate single-flight scope so repeated
  -- keypresses still cannot spawn an unbounded number of table scans.
  if scope == "metadata_picker" and jobs.count(bufnr, scope) >= 1 then
    if spec.cleanup then spec.cleanup() end
    callback({ code = -1, stderr = "Database table metadata is already loading", busy = true })
    return nil
  end
  local max_bytes = positive_number(opts.max_output_bytes, M.max_output_bytes())
  -- Interactive query/export/EXPLAIN calls intentionally omit this option and
  -- run until completion or manual cancellation. Background metadata and
  -- connection probes pass their own short deadlines.
  local timeout_ms = positive_number(opts.timeout_ms, nil)
  local stdout_chunks, stderr_chunks = {}, {}
  local bytes = 0
  local exceeded, timed_out, cancelled, completed = false, false, false, false
  local stop_requested, stop_signal_sent = false, false
  local process
  local timer = timeout_ms and vim.uv.new_timer() or nil
  local escalation_timer
  local tracked = {}

  local function cleanup()
    if timer and not timer:is_closing() then
      timer:stop()
      timer:close()
    end
    if spec.cleanup then
      spec.cleanup()
      spec.cleanup = nil
    end
  end

  local function close_escalation_timer()
    if escalation_timer and not escalation_timer:is_closing() then
      escalation_timer:stop()
      escalation_timer:close()
    end
    escalation_timer = nil
  end

  local function arm_escalation()
    if escalation_timer or completed or not process then return end
    local ok, handle = pcall(vim.uv.new_timer)
    if not ok or not handle then return end
    escalation_timer = handle
    local started = pcall(function()
      handle:start(
        CANCEL_GRACE_MS,
        0,
        vim.schedule_wrap(function()
          if completed then
            close_escalation_timer()
            return
          end
          close_escalation_timer()
          if process then pcall(function() process:kill(9) end) end
        end)
      )
    end)
    if not started then close_escalation_timer() end
  end

  local function request_stop_signal()
    if not process or stop_signal_sent then return end
    stop_signal_sent = true
    pcall(function() process:kill(15) end)
    arm_escalation()
  end

  local function stop(reason)
    if completed then return end
    if reason == "limit" then
      exceeded = true
    elseif reason == "timeout" then
      timed_out = true
    elseif reason == "cancelled" then
      cancelled = true
    end
    stop_requested = true
    request_stop_signal()
    cleanup()
  end

  function tracked:kill() stop("cancelled") end

  local function collect(target, err, data)
    if err and err ~= "" then
      stderr_chunks[#stderr_chunks + 1] = tostring(err)
      bytes = bytes + #tostring(err)
    end
    if data and data ~= "" and not exceeded then
      bytes = bytes + #data
      if bytes > max_bytes then
        stop("limit")
      else
        target[#target + 1] = data
      end
    end
  end

  if opts.on_start then
    local started, start_error = pcall(opts.on_start)
    if not started then
      completed = true
      cleanup()
      callback({ code = -1, stderr = tostring(start_error) })
      return nil
    end
  end

  if timer then timer:start(timeout_ms, 0, vim.schedule_wrap(function() stop("timeout") end)) end
  local ok, system_result = pcall(
    vim.system,
    cmd,
    {
      stdin = opts.stdin,
      text = true,
      env = spec.env,
      stdout = function(err, data) collect(stdout_chunks, err, data) end,
      stderr = function(err, data) collect(stderr_chunks, err, data) end,
    },
    vim.schedule_wrap(function(result)
      completed = true
      close_escalation_timer()
      jobs.untrack(bufnr, tracked, scope)
      cleanup()
      result = result or { code = -1 }
      result.stdout = join_chunks(stdout_chunks, result.stdout)
      result.stderr = join_chunks(stderr_chunks, result.stderr)
      result.output_limit = exceeded
      result.timed_out = timed_out
      result.cancelled = cancelled
      callback(result)
    end)
  )

  if not ok then
    completed = true
    cleanup()
    callback({ code = -1, stderr = tostring(system_result) })
    return nil
  end

  process = system_result
  if stop_requested then request_stop_signal() end
  if not completed then jobs.track(bufnr, tracked, scope) end
  return tracked
end

---@param bufnr? integer
function M.cancel(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local count = jobs.kill_for_buf(bufnr, "query")
  count = count + jobs.kill_for_buf(bufnr, "export")
  count = count + jobs.kill_for_buf(bufnr, "explain")
  if count > 0 then require("core.notify").notify("db_query_cancelled") end
end

return M
