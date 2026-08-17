-- blink.cmp source for context-correct embedded GraphQL fields.

local source = {}

function source.new()
  return setmetatable({}, { __index = source })
end

function source:enabled()
  return require("plugins.kulala.graphql").is_context()
end

function source:get_completions(context, callback)
  local cancelled = false
  local cancel_cached
  local cancel_request

  local function respond(error, response)
    if cancelled then return end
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

  -- Environment discovery is asynchronous on the first completion in a
  -- project. Starting the GraphQL probe before it finishes can resolve the
  -- request URL twice with different environments and discard a valid result
  -- as "GraphQL completion source changed".
  require("plugins.kulala.environment").with_active(context.bufnr, function()
    if cancelled then return end
    local graphql = require("plugins.kulala.graphql")
    cancel_cached = graphql.cached_request(
      context.bufnr,
      context.cursor[1] - 1,
      context.cursor[2],
      function(items)
        if cancelled then return end
        if items and #items > 0 then
          respond(nil, { isIncomplete = false, items = items })
          return
        end
        cancel_request = graphql.request(
          context.bufnr,
          context.cursor[1] - 1,
          context.cursor[2],
          respond
        )
      end
    )
  end)

  return function()
    cancelled = true
    if cancel_cached then cancel_cached() end
    if cancel_request then cancel_request() end
  end
end

return source
