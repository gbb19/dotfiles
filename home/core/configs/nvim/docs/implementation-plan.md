# Neovim configuration improvement plan

## Objective

Resolve the five actionable findings from the configuration review while
preserving the existing package manager, workspace boundaries, and editing
workflow. Implementation is delegated to Luna agents with max reasoning;
the coordinating agent reviews the changes and runs final verification.

## Scope

- Correct TypeScript-family formatter detection and filetype-specific overrides.
- Recognize supported TypeScript ESLint configuration filenames.
- Expose buffer-local and global format-on-save controls.
- Investigate and fix the observed Diffview review and workspace-session failures.
- Bring repository formatting checks into a passing state.

Additional plugins, snippets, debugger adapters, completion behavior changes,
package upgrades, and arbitrary formatter timeout changes are outside this work.

## Implementation steps

1. **Formatter selection and language configuration**
   - Select Oxfmt only from formatter configuration or an explicit override.
   - Recognize supported Oxfmt configuration filenames.
   - Resolve overrides using the actual JavaScript/TypeScript buffer filetype.
   - Recognize ESLint configuration files written in TypeScript.
   - Add regression coverage for detection and override precedence.
2. **Format-on-save controls**
   - Reuse existing global and buffer-local disable flags.
   - Provide discoverable commands and keymaps with effective-state feedback.
   - Preserve Safe Mode restrictions and the existing timeout.
   - Document the controls and verify scope isolation.
3. **Asynchronous behavior and test reliability**
   - Reproduce the Diffview highlight restoration failure and investigate the
     ordering of base-revision resolution, rename discovery, and rendering.
   - Investigate active-terminal detection during workspace-session restore.
   - Fix production defects or fixture synchronization as supported by evidence.
   - Add deterministic regressions without weakening existing guards.
4. **Review and verification**
   - Review changes against workspace/session contracts.
   - Run focused tests, then `./tests/run.sh`.
   - Run `stylua --check init.lua lua ftplugin tests` and `git diff --check`.
   - Run a headless startup smoke test.
   - Check health interactively for language-tooling changes when a UI is
     available; clearly record any remaining manual checks.
   - Update relevant documentation and report results without committing.

## Acceptance criteria

- Oxlint configuration alone cannot change the selected formatter.
- JS, JSX, TS, and TSX overrides select the intended formatter independently.
- Supported ESLint TypeScript configuration files enable project detection.
- Format-on-save controls clearly distinguish buffer and global state.
- Diffview restores renamed-file highlights after an asynchronous refresh.
- Session restore continues to refuse active workspace terminal commands.
- Automated checks pass, or any external blocker is reported precisely.

## Progress

- [x] Review findings and define implementation scope.
- [x] Delegate implementation to Luna agents with max reasoning.
- [ ] Complete language and formatting fixes.
- [x] Complete asynchronous behavior fixes.
- [ ] Review changes and complete verification.

The Diffview ordering defect has a deterministic regression test. The original
workspace-session terminal failure did not recur in focused repetitions; its
assertion now records the restore result, terminal job state, and ownership to
make any recurrence diagnosable. The production terminal guard is unchanged.
