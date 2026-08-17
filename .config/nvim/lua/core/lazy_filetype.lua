-- Load a FileType plugin only after workspace security allows the buffer.
--
-- This intentionally does not use `once = true`: a rejected buffer can fire
-- the event before an allowed buffer does.

local M = {}

---@param opts {group: string|number, pattern: string|string[], allowed: fun(bufnr: integer): boolean, load: fun(), on_error: fun(err: any): nil|false}
function M.setup(opts)
  local loaded = false
  local autocmd_id

  autocmd_id = vim.api.nvim_create_autocmd("FileType", {
    group = opts.group,
    pattern = opts.pattern,
    callback = function(args)
      if loaded or not opts.allowed(args.buf) then return end

      local ok, err = pcall(opts.load)
      if not ok then
        if opts.on_error then opts.on_error(err) end
        return
      end

      loaded = true
      if autocmd_id then
        pcall(vim.api.nvim_del_autocmd, autocmd_id)
        autocmd_id = nil
      end
    end,
  })

  return {
    is_loaded = function() return loaded end,
    autocmd_id = autocmd_id,
  }
end

return M
