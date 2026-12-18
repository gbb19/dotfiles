-- Normalize filetypes whose built-in names differ from the language modules.

-- Neovim detects .tf as `tf`, while this config's Terraform tools use `terraform`.
vim.filetype.add({ extension = { tf = "terraform" } })
