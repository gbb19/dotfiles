$ErrorActionPreference = 'Stop'

function Invoke-NvimTest {
  param([Parameter(Mandatory = $true)][string]$Script)

  $lua = "local ok, err = pcall(dofile, '$Script'); if not ok then io.stderr:write(tostring(err) .. '\n'); vim.cmd('cquit 1') end"
  $arguments = @(
    '--headless', '-n', '-i', 'NONE',
    '--cmd', 'let g:workspace_security_test_trusted = v:true | let g:workspace_session_test_directory = tempname() | let g:theme_test_state_path = tempname()',
    "+lua $lua",
    '+qa'
  )
  & nvim @arguments
  if ($LASTEXITCODE -ne 0) {
    throw "Neovim test failed: $Script"
  }
  Write-Host ''
}

$repositoryRoot = Split-Path -Parent $PSScriptRoot
Push-Location $repositoryRoot
try {
  $tests = @(
    'tests/windows.lua',
    'tests/workspace_restart.lua',
    'tests/workspace_session.lua',
    'tests/snacks_files.lua',
    'tests/git_repo.lua',
    'tests/git_branches.lua',
    'tests/git_feature.lua',
    'tests/diffview_action_slots.lua',
    'tests/diffview_actions_async.lua',
    'tests/diffview_line_feature_async.lua',
    'tests/lsp_config.lua',
    'tests/database_completion.lua',
    'tests/theme.lua',
    'tests/packages.lua',
    'tests/languages.lua',
    'tests/plugin_entrypoints.lua',
    'tests/module_cycles.lua'
  )
  foreach ($test in $tests) {
    Invoke-NvimTest -Script $test
  }
}
finally {
  Pop-Location
}
