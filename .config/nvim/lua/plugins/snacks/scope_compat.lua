-- Compatibility and boundary hardening for Snacks scope detection.
--
-- When cursor is on a blank line between statements inside a function/method,
-- Treesitter's nextnonblank lookup can resolve a child statement block (like `if`)
-- that starts *below* the cursor and does not contain the cursor's line.
-- This wrapper ensures that any detected scope expands to enclose the cursor position.

local M = {}

function M.install(snacks)
  if not snacks or not snacks.scope or type(snacks.scope.get) ~= "function" then return false end
  if snacks.scope._workspace_scope_containment_guarded then return false end

  local original_get = snacks.scope.get
  snacks.scope.get = function(cb, opts)
    return original_get(function(scope)
      if scope and opts and opts.pos and type(opts.pos[1]) == "number" then
        local line = opts.pos[1]
        if (line < scope.from or line > scope.to) and type(scope.expand) == "function" then
          local expanded = scope:expand(line)
          if expanded then
            if opts.edge and type(expanded.with_edge) == "function" then
              expanded = expanded:with_edge()
            end
            scope = expanded
          end
        end
      end
      return cb(scope)
    end, opts)
  end

  snacks.scope._workspace_scope_containment_guarded = true
  return true
end

return M
