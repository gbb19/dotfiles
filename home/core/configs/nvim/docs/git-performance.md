# Git command performance review

Production Git pickers and explicit Diffview actions use asynchronous service
boundaries. Branch and worktree pickers open without waiting for worktree
context; branch discovery, buffer status decoration, and line-feature resolution
also suspend their UI tasks while dependent Git commands run. Each picker/action
captures its tab and cwd, cancels active work on close or reopen, and suppresses
stale callbacks.

The synchronous `core.git.repo.root()`/`current_branch()` and
`core.git.worktrees.context()` functions remain compatibility APIs for bounded
callers and pure setup/tests. New UI callers should use the corresponding
`*_async` functions instead of adding another synchronous Git preflight.
Parsing functions remain synchronous and pure. Async services preserve the
existing local-before-remote ordering and return cancellation functions so
large repositories do not block Neovim's event loop.
