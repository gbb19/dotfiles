-- Terraform language support.

---@type LanguageConfig
return {
  lsp = {
    servers = { "terraformls" },
    mason = { "terraformls" },
  },
  formatters = {
    terraform = { "terraform_fmt" },
    ["terraform-vars"] = { "terraform_fmt" },
  },
  treesitter = { "terraform", "hcl" },
}
