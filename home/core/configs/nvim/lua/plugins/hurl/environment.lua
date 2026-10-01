-- lua/plugins/hurl/environment.lua
-- Project-scoped environment variable discovery, selection, and persistence for Hurl.

local M = {}

local PROJECT_ENVIRONMENTS = "HurlProjectEnvironments"
local states = {}

local function normalize(path)
  if not path or path == "" then return nil end
  return vim.fs.normalize(vim.fn.fnamemodify(path, ":p"))
end

local function source_path(bufnr)
  if not bufnr or not vim.api.nvim_buf_is_valid(bufnr) then return nil end
  local name = vim.api.nvim_buf_get_name(bufnr)
  if name == "" then return nil end
  return normalize(name)
end

local PROJECT_MARKERS = {
  "package.json",
  "Cargo.toml",
  "go.mod",
  "pyproject.toml",
  "pom.xml",
  "build.gradle",
  "deno.json",
  "flake.nix",
  "Makefile",
}

local function is_ancestor(parent, child)
  if not parent or not child then return false end
  parent = normalize(parent)
  child = normalize(child)
  if not parent or not child or parent == child then return false end
  if not parent:match("/$") then parent = parent .. "/" end
  return child:sub(1, #parent) == parent
end

local function is_ancestor_or_same(parent, child)
  if not parent or not child then return false end
  parent = normalize(parent)
  child = normalize(child)
  if parent == child then return true end
  return is_ancestor(parent, child)
end

local function has_env_files(dir)
  if not dir or vim.fn.isdirectory(dir) ~= 1 then return false end
  for name, fs_type in vim.fs.dir(dir) do
    if fs_type == "file" or fs_type == "link" then
      if name:match("^%.env") or name:match("%.env$") or name == "vars.env" or name:match("%.properties$") then
        return true
      end
    end
  end
  return false
end

local function is_valid_git_root(dir)
  if not dir or dir == "" or dir == "/" or dir == "/tmp" then return false end
  local git_path = vim.fs.joinpath(dir, ".git")
  local stat = vim.uv.fs_stat(git_path)
  if not stat then return false end
  return true
end

local function find_git_root(start_dir)
  local curr = normalize(start_dir)
  local home = normalize(vim.env.HOME)
  while curr and curr ~= "" and curr ~= "/" and curr ~= "/tmp" do
    if is_valid_git_root(curr) then
      return curr
    end
    if curr == home then break end
    local parent = vim.fs.dirname(curr)
    if not parent or parent == curr then break end
    curr = parent
  end
  return nil
end

---@param bufnr? integer
---@return string
function M.project_root(bufnr)
  local path = source_path(bufnr or vim.api.nvim_get_current_buf())
  local ok_sec, sec = pcall(require, "core.workspace_security")
  local ok_tabs, tabs = pcall(require, "core.workspace_tabs")
  local current_root = (ok_sec and sec.current_root and sec.current_root())
    or (ok_tabs and tabs.root and tabs.root())
    or (ok_sec and sec.root)
    or vim.fn.getcwd()
  current_root = normalize(current_root) or "."

  if not path then
    return current_root
  end

  local directory = vim.fs.dirname(path)

  -- 1. Git repository boundary takes precedence (excluding system /tmp or root /)
  local git_root = find_git_root(directory)
  if git_root then
    return normalize(git_root)
  end

  -- 2. If the file is within the active workspace/cwd (where nvim was launched),
  -- that directory is the workspace boundary (matching plugins.database.db).
  local relative = vim.fs.relpath(current_root, path)
  if relative and relative ~= ".." and not relative:match("^%.%.[/\\]") then
    return current_root
  end

  -- 3. Walk upward to find the highest ancestor directory containing .env files (bounded by home and root)
  local home = normalize(vim.env.HOME)
  local curr = directory
  local highest_env = nil
  while curr and curr ~= "" and curr ~= home and curr ~= "/" do
    if has_env_files(curr) then
      highest_env = curr
    end
    local parent = vim.fs.dirname(curr)
    if not parent or parent == curr then break end
    curr = parent
  end

  if highest_env then
    return highest_env
  end

  return normalize(directory)
end

local function persisted()
  local envs = vim.g[PROJECT_ENVIRONMENTS]
  return type(envs) == "table" and envs or {}
end

local function persist(project, env)
  if not project then return end
  local envs = persisted()
  envs[project] = env
  vim.g[PROJECT_ENVIRONMENTS] = envs
end

local function resolve_start_dir(root, bufnr_or_path)
  if type(bufnr_or_path) == "number" then
    local path = source_path(bufnr_or_path)
    if path and path ~= "" then
      return vim.fs.dirname(path)
    end
  elseif type(bufnr_or_path) == "string" and bufnr_or_path ~= "" then
    if vim.fn.isdirectory(bufnr_or_path) == 1 then
      return normalize(bufnr_or_path)
    else
      return vim.fs.dirname(normalize(bufnr_or_path))
    end
  end
  return normalize(root)
end

local function directory_chain(start_dir, stop_dir)
  local dirs = {}
  local seen = {}
  local current = normalize(start_dir)
  local stop = stop_dir and normalize(stop_dir) or nil

  while current and current ~= "" and not seen[current] do
    seen[current] = true
    dirs[#dirs + 1] = current
    if stop and current == stop then
      break
    end
    local parent = vim.fs.dirname(current)
    if not parent or parent == current then
      break
    end
    current = parent
  end

  if stop and stop ~= "" and not seen[stop] and vim.fn.isdirectory(stop) == 1 then
    dirs[#dirs + 1] = stop
  end

  return dirs
end

local function parse_env_name(fname)
  local name = fname:match("^%.env%.(.*)$") or fname:match("^(.*)%.env$") or fname:match("^(.*)%.properties$")
  if not name or name == "" then
    name = fname == ".env" and "default" or fname
  end
  return name:gsub("^%.", "")
end

local function scan_dir_env_files(dir)
  local files = {}
  if not dir or vim.fn.isdirectory(dir) ~= 1 then return files end
  for name, fs_type in vim.fs.dir(dir) do
    if fs_type == "file" or fs_type == "link" then
      if name:match("^%.env") or name:match("%.env$") or name == "vars.env" or name:match("%.properties$") then
        files[#files + 1] = {
          name = parse_env_name(name),
          file = name,
          path = normalize(vim.fs.joinpath(dir, name)),
        }
      end
    end
  end
  table.sort(files, function(a, b) return a.file < b.file end)
  return files
end

---Discover environment files by walking upward from file location to project root,
---as well as exploring root level environments.
---Closest environment file takes precedence for simple names; ancestor collisions
---are registered with scoped names (e.g. 'root:local').
---@param root string
---@param bufnr_or_path? integer|string
---@return table<string, string> mapping of env_name -> file_path
function M.discover_envs(root, bufnr_or_path)
  root = normalize(root) or "."
  local start_dir = resolve_start_dir(root, bufnr_or_path)
  local dirs = directory_chain(start_dir, root)

  local env_map = {}
  local seen_names = {}

  -- Walk upward: dirs[1] is the closest folder, dirs[#dirs] is root
  for _, dir in ipairs(dirs) do
    local files = scan_dir_env_files(dir)
    for _, item in ipairs(files) do
      local name = item.name
      if not env_map[name] then
        -- Closest directory gets the canonical simple name
        env_map[name] = item.path
        seen_names[name] = dir
      elseif seen_names[name] ~= dir then
        -- Name collision with a closer folder: register scoped name
        local rel = vim.fs.relpath(root, dir)
        local scope = (rel and rel ~= "." and rel ~= "") and rel or "root"
        local scoped_name = scope .. ":" .. name
        if not env_map[scoped_name] then
          env_map[scoped_name] = item.path
        end
      end
    end
  end

  -- If start_dir was root or if root has subdirectories with .env files,
  -- also check root downwards (up to limit 20) so subfolder envs are discovered if editing at root
  if start_dir == root then
    local candidates = vim.fs.find(function(name)
      return name:match("^%.env") or name:match("%.env$") or name == "vars.env" or name:match("%.properties$")
    end, {
      path = root,
      type = "file",
      limit = 20,
    })
    for _, path in ipairs(candidates) do
      local fname = vim.fs.basename(path)
      local name = parse_env_name(fname)
      local norm_path = normalize(path)
      if not env_map[name] then
        env_map[name] = norm_path
      end
      local dir = vim.fs.dirname(norm_path)
      if dir ~= root then
        local rel = vim.fs.relpath(root, dir)
        if rel and rel ~= "." and rel ~= "" then
          local scoped = rel .. ":" .. name
          if not env_map[scoped] then
            env_map[scoped] = norm_path
          end
        end
      end
    end
  end

  return env_map
end

---@param bufnr? integer
---@return string|nil env_name
function M.get(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local root = M.project_root(bufnr)
  local path = source_path(bufnr)
  local dir = path and vim.fs.dirname(path) or root

  -- Check persisted: first check directory-specific, then root
  local envs = persisted()
  local active = envs[dir] or envs[root]
  if active and active ~= "" then return active end

  -- Fallback to discovering available environments (closest first)
  local env_map = M.discover_envs(root, bufnr)
  local names = vim.tbl_keys(env_map)
  table.sort(names)

  -- Preferred default names
  for _, candidate in ipairs({ "local", "dev", "development", "default" }) do
    if env_map[candidate] then
      persist(dir, candidate)
      return candidate
    end
  end

  if #names > 0 then
    -- Avoid prod by default
    for _, name in ipairs(names) do
      if not name:lower():find("prod", 1, true) then
        persist(dir, name)
        return name
      end
    end
    persist(dir, names[1])
    return names[1]
  end

  return nil
end

---@param bufnr? integer
---@param env_name string
function M.set(bufnr, env_name)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local root = M.project_root(bufnr)
  local path = source_path(bufnr)
  local dir = path and vim.fs.dirname(path) or root
  persist(dir, env_name)
  if not persisted()[root] then
    persist(root, env_name)
  end
end

---Resolve the ordered list of environment files participating in variable inheritance.
---Top-down: base .env files (root -> leaf) -> flavor .env.<active> files (root -> leaf) -> selected file.
---@param root string
---@param bufnr_or_path? integer|string
---@param selected_file? string
---@param active_name? string
---@return string[]
function M.resolve_inheritance_chain(root, bufnr_or_path, selected_file, active_name)
  if vim.g.HurlInheritParentEnv == false then
    return selected_file and { selected_file } or {}
  end

  local start_dir = resolve_start_dir(root, bufnr_or_path)
  local dirs_leaf_to_root = directory_chain(start_dir, root)

  -- Reverse to top-down: root -> ... -> leaf
  local dirs_top_down = {}
  for i = #dirs_leaf_to_root, 1, -1 do
    dirs_top_down[#dirs_top_down + 1] = dirs_leaf_to_root[i]
  end

  local base_files = {}
  local flavor_files = {}

  local function add_if_exists(target_list, path)
    if path and vim.fn.filereadable(path) == 1 then
      local norm = normalize(path)
      if norm and not vim.tbl_contains(target_list, norm) then
        target_list[#target_list + 1] = norm
      end
    end
  end

  -- Extract clean flavor name (e.g. 'root:staging' -> 'staging')
  local clean_flavor = active_name and active_name:match(":(.+)$") or active_name

  for _, dir in ipairs(dirs_top_down) do
    -- 1. Base env files (.env, vars.env)
    add_if_exists(base_files, vim.fs.joinpath(dir, ".env"))
    add_if_exists(base_files, vim.fs.joinpath(dir, "vars.env"))

    -- 2. Flavor env files (.env.<flavor>, <flavor>.env, etc.)
    if clean_flavor and clean_flavor ~= "default" then
      add_if_exists(flavor_files, vim.fs.joinpath(dir, ".env." .. clean_flavor))
      add_if_exists(flavor_files, vim.fs.joinpath(dir, clean_flavor .. ".env"))
      add_if_exists(flavor_files, vim.fs.joinpath(dir, clean_flavor .. ".properties"))
    end
  end

  local chain = {}
  local seen = {}

  -- Add base files in top-down order (excluding selected_file which comes last)
  for _, f in ipairs(base_files) do
    if not seen[f] and f ~= selected_file then
      seen[f] = true
      chain[#chain + 1] = f
    end
  end

  -- Add flavor files in top-down order (excluding selected_file which comes last)
  for _, f in ipairs(flavor_files) do
    if not seen[f] and f ~= selected_file then
      seen[f] = true
      chain[#chain + 1] = f
    end
  end

  -- Selected file is the final, authoritative override
  if selected_file and vim.fn.filereadable(selected_file) == 1 then
    local norm = normalize(selected_file)
    if norm then
      chain[#chain + 1] = norm
    end
  end

  return chain
end

---Get the active inheritance chain of environment files for a buffer.
---@param bufnr? integer
---@return string[]
function M.chain(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local root = M.project_root(bufnr)
  local active = M.get(bufnr)
  if not active then return {} end

  local env_map = M.discover_envs(root, bufnr)
  local selected_file = env_map[active]
  return M.resolve_inheritance_chain(root, bufnr, selected_file, active)
end

---Return CLI flags for the active environment with cascading inheritance.
---@param bufnr? integer
---@return string[] flags
function M.flags(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local file_chain = M.chain(bufnr)
  local flags = {}
  for _, file in ipairs(file_chain) do
    if vim.fn.filereadable(file) == 1 then
      flags[#flags + 1] = "--variables-file"
      flags[#flags + 1] = file
    end
  end
  return flags
end

---Check if secrets should be masked in UI (autocomplete and hover).
---Defaults to true. Configurable via vim.g.HurlMaskSecrets.
---@return boolean
function M.is_secret_masked()
  if vim.g.HurlMaskSecrets == false then
    return false
  end
  return true
end

---Mask a sensitive value.
---@param val string
---@return string
function M.mask_value(val)
  return "••••••••"
end

---Toggle masking of secret variables between masked and revealed.
function M.toggle_secrets()
  if vim.g.HurlMaskSecrets == false then
    vim.g.HurlMaskSecrets = true
    require("core.notify").notify("hurl_secrets_toggle", "Hurl secrets are now masked (••••••••)", {
      title = "Hurl Security",
    })
  else
    vim.g.HurlMaskSecrets = false
    require("core.notify").notify("hurl_secrets_toggle", "Hurl secrets are now revealed (plain text)", {
      title = "Hurl Security",
    })
  end
end

local env_file_cache = {}

local function parse_env_file_variables(file)
  local vars = {}
  local fname = vim.fn.fnamemodify(file, ":t")
  local next_is_secret = false
  local in_secrets_block = false

  for _, line in ipairs(vim.fn.readfile(file)) do
    local trimmed = line:match("^%s*(.-)%s*$")
    local lower = trimmed:lower()

    if lower:match("^#%s*@secrets?%s*$") or lower:match("^#%s*%[secrets?%]%s*$") then
      next_is_secret = true
    elseif lower:match("^#%s*%[secrets?:begin%]%s*$") or lower:match("^#%s*%[begin%-secrets%]%s*$") then
      in_secrets_block = true
    elseif lower:match("^#%s*%[secrets?:end%]%s*$") or lower:match("^#%s*%[end%-secrets%]%s*$") or lower:match("^#%s*%[/secrets?%]%s*$") then
      in_secrets_block = false
    elseif trimmed:match("^#") then
      -- regular comment line, preserve next_is_secret if it was preceded by # @secret
    elseif trimmed == "" then
      -- blank line, preserve next_is_secret
    else
      local has_inline_secret = lower:match("#%s*@secrets?%s*$") ~= nil or lower:match("#%s*%[secrets?%]%s*$") ~= nil
      local clean = line:gsub("^%s*export%s+", "")
      if has_inline_secret then
        clean = clean:gsub("%s*#.*$", "")
      end
      local k, v = clean:match("^%s*([%w_]+)%s*[:=]%s*(.-)%s*$")
      if k and v then
        v = v:gsub('^["\']', ''):gsub('["\']$', '')
        local is_sec = next_is_secret or in_secrets_block or has_inline_secret
        vars[k] = {
          name = k,
          value = v,
          source = fname,
          file = file,
          kind = "env",
          is_secret = is_sec or false,
        }
        next_is_secret = false
      end
    end
  end

  return vars
end

local function get_cached_env_file_vars(file)
  local stat = vim.uv.fs_stat(file)
  local mtime = stat and stat.mtime and (stat.mtime.sec * 1e9 + (stat.mtime.nsec or 0)) or 0
  local cached = env_file_cache[file]
  if cached and cached.mtime == mtime then
    return cached.vars
  end
  local parsed = parse_env_file_variables(file)
  env_file_cache[file] = { mtime = mtime, vars = parsed }
  return parsed
end

---Clear cached environment file variables.
function M.clear_cache()
  env_file_cache = {}
end

---Get all defined variables for a buffer (combining environment chain, captures, and options).
---Supports pragma directives in .env:
---  Line annotation:   # @secret
---  Inline annotation: KEY=VALUE # @secret
---  Block annotation:  # [secrets:begin] ... # [secrets:end]
---@param bufnr? integer
---@param max_line? integer Optional max line for buffer captures/options
---@return table<string, { name: string, value: string, source: string, kind: string, is_secret: boolean, line?: integer, file?: string }>
function M.get_all_variables(bufnr, max_line)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local vars = {}

  -- 1. Environment variables from inheritance chain (base -> overrides)
  local file_chain = M.chain(bufnr)
  for _, file in ipairs(file_chain) do
    if vim.fn.filereadable(file) == 1 then
      local file_vars = get_cached_env_file_vars(file)
      for k, item in pairs(file_vars) do
        local prev_sec = vars[k] and vars[k].is_secret
        vars[k] = {
          name = item.name,
          value = item.value,
          source = item.source,
          file = item.file,
          kind = item.kind,
          is_secret = item.is_secret or prev_sec or false,
        }
      end
    end
  end

  -- 2. Buffer captures and options
  if vim.api.nvim_buf_is_valid(bufnr) then
    local buffer_lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
    local limit = max_line and math.min(max_line, #buffer_lines) or #buffer_lines
    local in_captures = false
    local next_buf_secret = false
    local in_buf_secrets = false

    for idx = 1, limit do
      local l = buffer_lines[idx]
      local trimmed = l:match("^%s*(.-)%s*$")
      local lower = trimmed:lower()

      if lower:match("^#%s*@secrets?%s*$") or lower:match("^#%s*%[secrets?%]%s*$") then
        next_buf_secret = true
      elseif lower:match("^#%s*%[secrets?:begin%]%s*$") or lower:match("^#%s*%[begin%-secrets%]%s*$") then
        in_buf_secrets = true
      elseif lower:match("^#%s*%[secrets?:end%]%s*$") or lower:match("^#%s*%[end%-secrets%]%s*$") or lower:match("^#%s*%[/secrets?%]%s*$") then
        in_buf_secrets = false
      elseif l:match("^%s*%[Captures%]") then
        in_captures = true
      elseif l:match("^%s*%[") then
        in_captures = false
      elseif in_captures and not trimmed:match("^#") and trimmed ~= "" then
        local has_inline_secret = lower:match("#%s*@secrets?%s*$") ~= nil or lower:match("#%s*%[secrets?%]%s*$") ~= nil
        local clean = l
        if has_inline_secret then
          clean = clean:gsub("%s*#.*$", "")
        end
        local cap_k, cap_v = clean:match("^%s*([%w_]+)%s*:%s*(.-)%s*$")
        if cap_k and cap_v then
          vars[cap_k] = {
            name = cap_k,
            value = cap_v,
            source = "[Captures] L" .. idx,
            line = idx,
            kind = "capture",
            is_secret = next_buf_secret or in_buf_secrets or has_inline_secret or false,
          }
          next_buf_secret = false
        end
      elseif not in_captures and not trimmed:match("^#") and trimmed ~= "" then
        local has_inline_secret = lower:match("#%s*@secrets?%s*$") ~= nil or lower:match("#%s*%[secrets?%]%s*$") ~= nil
        local clean = l
        if has_inline_secret then
          clean = clean:gsub("%s*#.*$", "")
        end
        local opt_k, opt_v = clean:match("^%s*variable%s*[:=]%s*([%w_]+)%s*=%s*(.-)%s*$")
        if opt_k and opt_v then
          vars[opt_k] = {
            name = opt_k,
            value = opt_v,
            source = "[Options] L" .. idx,
            line = idx,
            kind = "option",
            is_secret = next_buf_secret or in_buf_secrets or has_inline_secret or false,
          }
          next_buf_secret = false
        end
      end
    end
  end

  return vars
end


---Interactive environment picker.
---@param bufnr? integer
---@param on_select? fun(selected: string)
function M.select(bufnr, on_select)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local root = M.project_root(bufnr)
  local env_map = M.discover_envs(root, bufnr)
  local names = vim.tbl_keys(env_map)
  table.sort(names)

  if #names == 0 then
    require("core.notify").notify("hurl_env_none", "No .env files found in parent chain or " .. root, {
      title = "Hurl Environment",
    })
    return
  end

  local current = M.get(bufnr)
  vim.ui.select(names, {
    prompt = "Select Hurl Environment:",
    format_item = function(item)
      local path = env_map[item] or ""
      local relative = vim.fs.relpath(root, path) or vim.fn.fnamemodify(path, ":.")
      local marker = item == current and " (active)" or ""
      local item_chain = M.resolve_inheritance_chain(root, bufnr, path, item)
      local inherit_info = #item_chain > 1 and (" [inherits %d parent/base]"):format(#item_chain - 1) or ""
      return ("%-20s [%s]%s%s"):format(item, relative, inherit_info, marker)
    end,
  }, function(choice)
    if choice then
      M.set(bufnr, choice)
      vim.cmd("redrawstatus")
      require("core.notify").notify(
        "hurl_result_active",
        ("Switched environment to '%s'"):format(choice),
        { title = "Hurl Environment" }
      )
      if on_select then on_select(choice) end
    end
  end)
end

return M
