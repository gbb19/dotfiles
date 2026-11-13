#!/usr/bin/env sh
set -eu

run_test() {
  script=$1
  nvim --headless -n -i NONE \
    --cmd "let g:workspace_security_test_trusted = v:true | let g:workspace_session_test_directory = tempname() | let g:theme_test_state_path = tempname()" \
    --cmd "set rtp^=." \
    "+lua package.path = './lua/?.lua;./lua/?/init.lua;' .. package.path; local ok, err = pcall(dofile, '$script'); if not ok then io.stderr:write(tostring(err) .. '\\n'); vim.cmd('cquit 1') end" \
    +qa
  printf '\n'
}

nvim --headless -n -i NONE --cmd "set rtp^=." --cmd "let g:workspace_session_test_directory = tempname() | let g:theme_test_state_path = tempname()" lua/core/workspace_security.lua \
  "+lua package.path = './lua/?.lua;./lua/?/init.lua;' .. package.path; local ok, err = pcall(dofile, 'tests/workspace_boundary.lua'); if not ok then io.stderr:write(tostring(err) .. '\\n'); vim.cmd('cquit 1') end" \
  +qa
printf '\n'

for script in \
  tests/characterization.lua \
  tests/indentation.lua \
  tests/bufferline_order.lua \
  tests/bufferline_navigation.lua \
  tests/bufferline_close_others.lua \
  tests/lazy_loading.lua \
  tests/snacks_dashboard_compat.lua \
  tests/hover.lua \
  tests/database_compare.lua \
  tests/backlog_regressions.lua \
  tests/workspace_security.lua \
  tests/workspace_restart.lua \
  tests/project_config.lua \
  tests/windows.lua \
  tests/snacks_files.lua \
  tests/snacks_review_preview.lua \
  tests/snacks_buffers.lua \
  tests/snacks_resume.lua \
  tests/snacks_terminal.lua \
  tests/snacks_scope.lua \
  tests/dashboard_filter.lua \
  tests/dashboard_git.lua \
  tests/worktrees.lua \
  tests/worktree_tabs.lua \
  tests/worktree_attach.lua \
  tests/workspace_lsp.lua \
  tests/workspace_primary_dormancy.lua \
  tests/workspace_transient_tabs.lua \
  tests/workspace_session.lua \
  tests/gitsigns.lua \
  tests/git_repo.lua \
  tests/git_branches.lua \
  tests/git_feature.lua \
  tests/diffview_action_slots.lua \
  tests/diffview_actions_async.lua \
  tests/diffview_line_feature_async.lua \
  tests/diffview_review_highlights.lua \
  tests/diffview_review.lua \
  tests/overseer_workspace.lua \
  tests/overseer_actions.lua \
  tests/overseer_auto_open.lua \
  tests/python.lua \
  tests/python_statusline.lua \
  tests/dap_config.lua \
  tests/database_state.lua \
  tests/database_statusline.lua \
  tests/database_dependencies.lua \
  tests/database_metadata.lua \
  tests/database_completion.lua \
  tests/database_sql.lua \
  tests/database_security.lua \
  tests/database_runtime.lua \
  tests/database_immediate_load.lua \
  tests/lsp_config.lua \
  tests/codebook_config.lua \
  tests/hurl_environment.lua \
  tests/hurl_runner.lua \
  tests/hurl_results.lua \
  tests/hurl_statusline.lua \
  tests/hurl_graphql.lua \
  tests/hurl_hover.lua \
  tests/hurl_completion.lua \
  tests/plugin_entrypoints.lua \
  tests/theme.lua \
  tests/packages.lua \
  tests/pack_updates.lua \
  tests/languages.lua \
  tests/modern_api.lua \
  tests/module_cycles.lua
do
  run_test "$script"
done
