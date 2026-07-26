# Verification

This is a reproducible checklist, not a permanent claim that later commits are
already verified.

## Required checks

Run from the Neovim config directory:

```sh
./tests/run.sh
git diff --check
nvim --headless -n -i NONE '+lua print("startup-ok")' +qa
```

The suite currently covers:

- Core commands, keymaps, autocmd groups, and Snacks configuration.
- Static and live Snacks resume-state behavior plus clear-search arguments.
- Dadbod state, dependency cycles, SQL parsing/export behavior, runtime
  mappings, and immediate SQL-buffer loading.
- Native LSP configuration, Mason server-name validity, SQL completion context,
  and cross-buffer completion-cache isolation.
- Sixteen plugin entrypoints and the full Lua module graph.

The tests use the plugins installed in Neovim's data directory. They are useful
integration and characterization tests, but are not hermetic: they do not prove
that a fresh machine can download every dependency, that an LSP attaches to a
real project, or that every interactive picker/session/DAP workflow works.

## Performance

Use `nvim --startuptime` and compare against a recorded baseline on the same
machine. The dashboard timer is informational and is not a stable pass/fail
benchmark.

On 2026-07-26 with Neovim 0.12.4, three warm headless runs measured:

- Empty startup: 30.2–31.2 ms.
- Opening `init.lua`: 107.3–108.1 ms.

Investigate meaningful regressions against this baseline. Do not treat a fixed
100 ms threshold across different machines as correctness.

## Health checks

Run `:checkhealth` interactively after the file-triggered plugins have loaded.
Headless checks can legitimately report inactive lazy-loaded plugins, missing UI
adapters, clipboard/tmux limitations, sandbox write failures, and missing
optional image/PDF/LaTeX/Mermaid tools. Record and fix core failures separately
from optional-feature warnings.
