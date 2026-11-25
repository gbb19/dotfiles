local tsc = require("plugins.lsp.servers.tsc")

local settings = {
  updateImportsOnFileMove = { enabled = "always" },
  inlayHints = {
    parameterNames = { enabled = "all", suppressWhenArgumentMatchesName = false },
    parameterTypes = { enabled = true },
    variableTypes = { enabled = true, suppressWhenArgumentMatchesName = false },
    propertyDeclarationTypes = { enabled = true },
    functionLikeReturnTypes = { enabled = true },
  },
  preferences = tsc.settings["js/ts"].preferences,
}
local typescript = vim.deepcopy(settings)
typescript.inlayHints.enumMemberValues = { enabled = true }

return {
  handlers = tsc.handlers,
  on_attach = tsc.on_attach,
  settings = {
    vtsls = { autoUseWorkspaceTsdk = true },
    typescript = typescript,
    javascript = settings,
  },
}
