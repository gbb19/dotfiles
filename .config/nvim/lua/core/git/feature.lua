local M = {}

local base_branches = {
  "dev",
  "develop",
  "origin/dev",
  "origin/develop",
  "master",
  "main",
  "origin/master",
  "origin/main",
  "staging",
  "origin/staging",
  "HEAD",
}

local function succeeds(command)
  vim.fn.system(command)
  return vim.v.shell_error == 0
end

local function system_lines(command)
  local output = vim.fn.system(command)
  if vim.v.shell_error ~= 0 then return nil end
  return vim.split(output, "\n", { plain = true, trimempty = true })
end

local function last_common_ancestry_commit(ancestry, first_parent)
  if not ancestry or not first_parent then return nil end
  local on_first_parent = {}
  for _, hash in ipairs(first_parent) do
    on_first_parent[hash] = true
  end

  local merge_commit
  for _, hash in ipairs(ancestry) do
    if on_first_parent[hash] then merge_commit = hash end
  end
  return merge_commit
end

function M.resolve_line_commit(file, line)
  local blame = vim.fn.system({
    "git",
    "blame",
    "-L",
    string.format("%d,%d", line, line),
    "--porcelain",
    file,
  })
  if vim.v.shell_error ~= 0 or blame == "" then return nil, "git_blame_failed" end

  local commit = blame:match("^(%x+)")
  if not commit or commit:match("^0+$") then return nil, "git_uncommitted" end

  local candidates = {}
  for _, branch in ipairs(base_branches) do
    if
      succeeds({ "git", "rev-parse", "--verify", branch })
      and succeeds({ "git", "merge-base", "--is-ancestor", commit, branch })
    then
      candidates[#candidates + 1] = branch
    end
  end

  if #candidates == 0 then return { commit = commit, kind = "commit", detail = commit:sub(1, 8) } end

  local target = candidates[1]
  if succeeds({ "git", "rev-parse", "--verify", commit .. "^2" }) then
    return {
      commit = commit,
      kind = "merge",
      detail = string.format("%s (merged in %s)", commit:sub(1, 8), target),
    }
  end

  local target_first_parent = vim.fn.system({ "git", "rev-list", "--first-parent", target })
  if vim.v.shell_error == 0 and target_first_parent:find(commit, 1, true) then
    return {
      commit = commit,
      kind = "commit",
      detail = string.format("%s (found on %s first-parent)", commit:sub(1, 8), target),
    }
  end

  local range = commit .. ".." .. target
  local merge_commit = last_common_ancestry_commit(
    system_lines({ "git", "rev-list", range, "--ancestry-path" }),
    system_lines({ "git", "rev-list", range, "--first-parent" })
  )
  if merge_commit then
    return {
      commit = merge_commit,
      kind = "merge",
      detail = string.format("%s (merged into %s)", merge_commit:sub(1, 8), target),
    }
  end

  return {
    commit = commit,
    kind = "commit",
    detail = string.format("%s (fallback)", commit:sub(1, 8)),
  }
end

---Resolve the commit introducing a line without blocking Neovim's UI.
---@param file string
---@param line integer
---@param cwd? string
---@param callback fun(result: table|nil, error?: string)
---@return fun() cancel
function M.resolve_line_commit_async(file, line, cwd, callback)
  cwd = cwd or vim.fn.getcwd()
  local cancelled = false
  local finished = false
  local active_process

  local function cancel()
    if cancelled or finished then return end
    cancelled = true
    local process = active_process
    active_process = nil
    if process and type(process.kill) == "function" then pcall(process.kill, process, 15) end
  end

  local function finish(result, error)
    if cancelled or finished then return end
    finished = true
    active_process = nil
    callback(result, error)
  end

  local function run(args, on_result)
    local process
    local ok, process_or_error = pcall(
      vim.system,
      vim.list_extend({ "git" }, args),
      { cwd = cwd, text = true },
      vim.schedule_wrap(function(result)
        if cancelled or finished or active_process ~= process then return end
        active_process = nil
        on_result(result)
      end)
    )
    if not ok then
      vim.schedule(function()
        if cancelled or finished then return end
        active_process = nil
        on_result({ code = -1, stdout = "", stderr = tostring(process_or_error) })
      end)
      return
    end
    process = process_or_error
    active_process = process
  end

  local commit
  local target

  local function finish_commit() finish({ commit = commit, kind = "commit", detail = commit:sub(1, 8) }, nil) end

  local function classify()
    run({ "rev-parse", "--verify", commit .. "^2" }, function(result)
      if result.code == 0 then
        finish({
          commit = commit,
          kind = "merge",
          detail = string.format("%s (merged in %s)", commit:sub(1, 8), target),
        }, nil)
        return
      end

      run({ "rev-list", "--first-parent", target }, function(first_parent_result)
        if first_parent_result.code == 0 and (first_parent_result.stdout or ""):find(commit, 1, true) then
          finish({
            commit = commit,
            kind = "commit",
            detail = string.format("%s (found on %s first-parent)", commit:sub(1, 8), target),
          }, nil)
          return
        end

        local range = commit .. ".." .. target
        run({ "rev-list", range, "--ancestry-path" }, function(ancestry_result)
          local ancestry = ancestry_result.code == 0
              and vim.split(ancestry_result.stdout or "", "\n", { plain = true, trimempty = true })
            or nil
          run({ "rev-list", range, "--first-parent" }, function(first_parent_range_result)
            local first_parent_range = first_parent_range_result.code == 0
                and vim.split(first_parent_range_result.stdout or "", "\n", { plain = true, trimempty = true })
              or nil
            local merge_commit = last_common_ancestry_commit(ancestry, first_parent_range)
            if merge_commit then
              finish({
                commit = merge_commit,
                kind = "merge",
                detail = string.format("%s (merged into %s)", merge_commit:sub(1, 8), target),
              }, nil)
              return
            end
            finish({
              commit = commit,
              kind = "commit",
              detail = string.format("%s (fallback)", commit:sub(1, 8)),
            }, nil)
          end)
        end)
      end)
    end)
  end

  local function find_base(index)
    local branch = base_branches[index]
    if not branch then
      finish_commit()
      return
    end

    run({ "rev-parse", "--verify", branch }, function(result)
      if result.code ~= 0 then
        find_base(index + 1)
        return
      end
      run({ "merge-base", "--is-ancestor", commit, branch }, function(ancestor_result)
        if ancestor_result.code == 0 then
          target = branch
          classify()
        else
          find_base(index + 1)
        end
      end)
    end)
  end

  run({ "blame", "-L", string.format("%d,%d", line, line), "--porcelain", file }, function(result)
    local blame = result.stdout or ""
    if result.code ~= 0 or blame == "" then
      finish(nil, "git_blame_failed")
      return
    end

    commit = blame:match("^(%x+)")
    if not commit or commit:match("^0+$") then
      finish(nil, "git_uncommitted")
      return
    end
    find_base(1)
  end)

  return cancel
end

M._test = { last_common_ancestry_commit = last_common_ancestry_commit }

return M
