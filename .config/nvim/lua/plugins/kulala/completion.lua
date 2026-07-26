-- blink.cmp source for context-correct embedded GraphQL fields.

local source = {}

function source.new()
  return setmetatable({}, { __index = source })
end

function source:enabled()
  return require("plugins.kulala.graphql").is_context()
end

function source:get_completions(context, callback)
  return require("plugins.kulala.graphql").request(
    context.bufnr,
    context.cursor[1] - 1,
    context.cursor[2],
    function(error, response)
      if error then
        callback({
          items = {},
          is_incomplete_backward = true,
          is_incomplete_forward = true,
        })
        return
      end
      callback({
        items = require("plugins.kulala.graphql").items(response),
        is_incomplete_backward = true,
        is_incomplete_forward = false,
      })
      local trigger_kind = context.trigger_kind or (context.trigger and context.trigger.kind)
      local manual = trigger_kind == "manual" or trigger_kind == 1
      if manual and type(response) == "table" and #(response.items or response) == 0 then
        vim.notify("No GraphQL fields returned. Run <leader>kg and check <leader>k? for environment/schema status.",
          vim.log.levels.WARN, { title = "Kulala GraphQL Completion" })
      end
    end
  )
end

return source
