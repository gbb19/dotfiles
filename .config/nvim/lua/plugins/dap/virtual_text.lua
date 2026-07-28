local M = {}

---@param virtual_text table
function M.setup(virtual_text)
  virtual_text.setup({
    enabled = true,
    enabled_commands = true,
    highlight_changed_variables = true,
    highlight_new_as_changed = true,
    show_stop_reason = true,
    commented = true,
    only_first_definition = false,
    all_references = true,
    display_callback = function(variable, _, _, _, options)
      if options.virt_text_pos == "inline" then
        return " = " .. variable.value
      end
      return variable.name .. " = " .. variable.value
    end,
    virt_text_pos = "eol",
  })
end

return M
