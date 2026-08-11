#!/usr/bin/env sh
set -eu

run_test() {
  script=$1
  if [ "$script" = tests/orgmode_config.lua ] || [ "$script" = tests/codebook_config.lua ]; then
    orgmode_test_directory=$(mktemp -d)
    status=0
    env ORG_DIRECTORY="$orgmode_test_directory" nvim --headless -n -i NONE \
      --cmd "let g:workspace_security_test_trusted = v:true | let g:workspace_session_test_directory = tempname()" \
      "+lua local ok, err = pcall(dofile, '$script'); if not ok then io.stderr:write(tostring(err) .. '\\n'); vim.cmd('cquit 1') end" \
      +qa || status=$?
    rm -rf -- "$orgmode_test_directory"
    printf '\n'
    if [ "$status" -ne 0 ]; then return "$status"; fi
    return
  fi

  nvim --headless -n -i NONE \
    --cmd "let g:workspace_security_test_trusted = v:true | let g:workspace_session_test_directory = tempname()" \
    "+lua local ok, err = pcall(dofile, '$script'); if not ok then io.stderr:write(tostring(err) .. '\\n'); vim.cmd('cquit 1') end" \
    +qa
  printf '\n'
}

nvim --headless -n -i NONE --cmd "let g:workspace_session_test_directory = tempname()" lua/core/workspace_security.lua \
  "+lua local ok, err = pcall(dofile, 'tests/workspace_boundary.lua'); if not ok then io.stderr:write(tostring(err) .. '\\n'); vim.cmd('cquit 1') end" \
  +qa
printf '\n'

for script in \
  tests/characterization.lua \
  tests/backlog_regressions.lua \
  tests/workspace_security.lua \
  tests/project_config.lua \
  tests/snacks_resume.lua \
  tests/snacks_terminal.lua \
  tests/dashboard_git.lua \
  tests/worktrees.lua \
  tests/worktree_tabs.lua \
  tests/worktree_attach.lua \
  tests/workspace_lsp.lua \
  tests/workspace_primary_dormancy.lua \
  tests/workspace_transient_tabs.lua \
  tests/workspace_session.lua \
  tests/gitsigns.lua \
  tests/diffview_review.lua \
  tests/overseer_workspace.lua \
  tests/dap_config.lua \
  tests/database_state.lua \
  tests/database_statusline.lua \
  tests/database_dependencies.lua \
  tests/database_sql.lua \
  tests/database_security.lua \
  tests/database_runtime.lua \
  tests/database_immediate_load.lua \
  tests/lsp_config.lua \
  tests/orgmode_config.lua \
  tests/orgmode_clipboard.lua \
  tests/codebook_config.lua \
  tests/kulala_config.lua \
  tests/kulala_upstream.lua \
  tests/kulala_environment.lua \
  tests/kulala_examples.lua \
  tests/kulala_inspect.lua \
  tests/kulala_graphql.lua \
  tests/kulala_progress.lua \
  tests/kulala_concurrency.lua \
  tests/kulala_results.lua \
  tests/kulala_schema.lua \
  tests/kulala_statusline.lua \
  tests/kulala_lsp.lua \
  tests/kulala_formatter.lua \
  tests/plugin_entrypoints.lua \
  tests/module_cycles.lua
do
  run_test "$script"
done
