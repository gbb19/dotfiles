require("core.packages").add("spider")

-- Use Ex commands so operator motions support dot-repeat.
for motion, description in pairs({
  w = "Next subword",
  e = "End of subword",
  b = "Previous subword",
  ge = "End of previous subword",
}) do
  vim.keymap.set({ "n", "o", "x" }, motion, ("<cmd>lua require('spider').motion('%s')<CR>"):format(motion), {
    desc = description,
  })
end
