-- All installed providers are on runtimepath; configure only the selected family.
require("core.packages").add("theme")
local theme = require("core.theme")
theme.setup()
return theme
