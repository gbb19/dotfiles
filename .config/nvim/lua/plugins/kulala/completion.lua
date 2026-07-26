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
    end
  )
end

return source
