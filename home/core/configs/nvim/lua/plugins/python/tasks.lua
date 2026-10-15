local M = {}

---Build templates with a captured source workspace/file, but resolve the selected
---interpreter when the user actually creates a task. Existing tasks keep it.
---@param root string
---@param filename? string
---@return table[]
function M.templates(root, filename)
  local environment = require("plugins.python.environment")
  local initial = environment.resolve(root)
  if not initial then return {} end
  local templates = {}
  local function add(name, arguments, needs_file)
    if needs_file and not filename then return end
    templates[#templates + 1] = {
      name = name,
      builder = function()
        local selected = environment.resolve(root) or initial
        return {
          name = name,
          cmd = selected.python,
          args = vim.deepcopy(arguments),
          cwd = root,
          env = environment.child_env(selected),
          components = { "default", { "python_guard", root = root, python = selected.python } },
        }
      end,
    }
  end
  add("Python: Run Current File", filename and { filename } or {}, true)
  add("Python: Pytest", { "-m", "pytest", "-q" })
  add("Python: Pytest Current File", filename and { "-m", "pytest", "-q", filename } or {}, true)
  return templates
end

---@param overseer table
function M.setup(overseer)
  overseer.register_template({
    name = "Python workspace tasks",
    condition = { filetype = "python" },
    -- Do not cache a file/workspace selection made before an asynchronous picker.
    cache_key = function() return nil end,
    generator = function()
      local environment = require("plugins.python.environment")
      local root = environment.root()
      local selected, err = environment.resolve(root)
      if not selected then
        require("core.notify").notify("python_tool_missing", err, { title = "Python Tasks" })
        return {}
      end
      local filename = vim.api.nvim_buf_get_name(0)
      local real = filename ~= "" and vim.uv.fs_realpath(filename) or nil
      local relative = real and vim.fs.relpath(root, real) or nil
      if not relative or relative == ".." or relative:match("^%.%.[/\\]") or not filename:match("%.py$") then
        filename = nil
      end
      return M.templates(root, filename)
    end,
  })
end

return M
