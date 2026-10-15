# Python

Nix and direnv provision Python, project dependencies, and developer tools.
Neovim uses the inherited environment unless you explicitly select a virtual
environment. There is no requirement for uv, pip, or another Neovim plugin.

## Tools and startup

Include these packages in your project's existing Nix devShell:

```nix
packages = [
  (pkgs.python3.withPackages (ps: [ ps.pytest ps.debugpy ]))
  pkgs.basedpyright
  pkgs.ruff
];
```

Add application libraries to the same `withPackages` list. This ensures the
Python interpreter can import them; listing Python libraries as unrelated
shell packages does not create one combined Python environment.

With a flake-based devShell, `.envrc` can contain `use flake`. After reviewing
and allowing it with `direnv allow`, open Neovim from that shell, or use:

```sh
direnv exec . nvim .
```

Trust the workspace when Neovim prompts. Workspace trust and direnv permission
are separate. Existing terminals and an already-running Neovim do not reload
direnv when you change the devShell; restart Neovim from the updated environment.
Workspace tabs share the process's inherited environment. Selected Python
venvs are tracked independently for each workspace/worktree.

The required executables are `python` (or `python3`),
`basedpyright-langserver`, `ruff`, and `debugpy-adapter`. The chosen Python
needs `pytest` installed to run tests. The debug adapter can live in the Nix
environment even when the program uses a separate venv.

`:PackLspInstall python` remains available to install the existing Mason LSP
tools and Python parser. It does not provision project dependencies or
debugpy. Mason is appended to PATH, so inherited tools take precedence.

## Select a virtual environment

Press `<leader>cv` or run `:PythonEnvSelect`. The picker offers:

- **Inherited environment**: Python from Neovim's PATH, typically Nix/direnv.
- Valid `.venv`, `venv`, and `env` directories directly under the workspace root.
- The current external venv, if one was selected previously.
- **Choose directory…**: enter any existing venv directory; relative paths use
  the workspace that opened the picker. `~` is supported.

The current choice is marked with `●`. Canceling leaves it unchanged. A venv
must contain `pyvenv.cfg` and an executable `bin/python`, or
`Scripts/python.exe` on Windows. Neovim does not create venvs or install packages.
Merely having a `.venv` directory does not switch the default interpreter.

`:PythonEnvInfo` shows the current interpreter, its source, and workspace.
`:PythonEnvReset` returns to the inherited environment.

In Python buffers, the statusbar shows `Python: .venv` (or the selected venv's
directory name), `Python: PATH` for inherited Python, or `Python: unavailable`
when no interpreter is available. It updates on selection/reset and when you
switch buffers or workspaces. Full interpreter paths remain available through
`:PythonEnvInfo`.

Explicit choices are remembered in private JSON files under
`stdpath("state")/python-envs`, keyed by canonical workspace root. Each worktree
can select its own venv. No preference is written into your project or editor
session snapshot. If a saved environment disappears or is invalid, Neovim
warns and uses inherited Python. Safe Mode does not apply saved choices.

Switching updates Basedpyright's interpreter for that workspace, so imports
and completion use the selected packages. New Python tasks and debug sessions
use the same interpreter. Existing tasks, restarts of those task instances,
and running debug sessions retain their original interpreter; create a new
task/session to use a new choice.

The selector does not activate a shell script or change global PATH or
`VIRTUAL_ENV`. Only the Python task/debuggee receives a child-process override.
The inherited Nix environment, including any `PYTHONPATH`, remains available.
Other terminals and arbitrary VS Code/shell tasks are unaffected.

## Editing

Python's native filetype settings use four-space indentation for both typing
and shifting lines, matching Ruff's default formatting. Other languages keep
their own filetype defaults. The dotfiles do not install a home-level
`.editorconfig`; a project's own `.editorconfig` can still override these
personal defaults. Keep project EditorConfig and formatter settings consistent.

- `Ctrl+Space`: request completion; `Tab`: accept the selected item.
- `gd`, `gr`, `gy`: definition, references, and type definition.
- `K`: hover; `<leader>ca`: code actions, including Ruff import organization.
- `<leader>cf`: format manually; saving also formats when enabled.
- `<leader>uf`: toggle buffer format-on-save; `<leader>uF`: toggle globally.

Basedpyright handles types, imports, and completion. Ruff handles linting and
code actions, while Conform runs `ruff format` with Black as a fallback.
Formatting does not sort imports; use the explicit Ruff code action.
Formatter/linter executables come from inherited PATH, independently of the
selected application interpreter. Put project Ruff settings in `pyproject.toml`
or `ruff.toml` and type-checking settings in the project's Basedpyright config.

## Run and test

From a Python buffer, press `<leader>tr` and choose:

- **Python: Run Current File**
- **Python: Pytest** (`python -m pytest -q`)
- **Python: Pytest Current File**

File tasks require a saved `.py` file inside the workspace. Task cwd is the
workspace root, even if the editor is in a subdirectory. The interpreter and
arguments are passed separately, so spaces in paths are supported. These
templates capture the source workspace/file and resolve the interpreter when
the task is created. They appear alongside existing VS Code and shell tasks.

Running a task automatically shows output/history at the bottom while keeping
editor focus. `<leader>to` toggles that dock, `<leader>ta` acts on an individual run, and
`<leader>tx` clears completed history. Inside the list use `dd` to dispose one
task and `X` to clear completed tasks. In terminal input mode, hold Ctrl and
press `\`, then `n`, to return to Normal mode.

## Debug

Set a breakpoint with `<leader>db`, then use `<leader>dc` to choose
**Python: Current File** or **Python: Pytest**. Existing DAP controls apply:
`<leader>do` step over, `<leader>di` step into, `<leader>dt` step out,
`<leader>du` toggle UI, and `<leader>dq` terminate. Both configurations use
the workspace root as cwd and an integrated terminal for program input.

Project `.vscode/launch.json` configurations with `type: "python"` can provide
their own explicit `pythonPath`; it takes precedence over the selector.

## Diagnose missing tools

Use `:PythonEnvInfo`, `:ConformInfo`, and `:checkhealth vim.lsp` after opening a
Python file. `:lua vim.print(vim.fn.exepath("ruff"))` shows the exact executable
Neovim will use. If a module is missing, check it with the interpreter shown
by `:PythonEnvInfo`, not an unrelated terminal's Python. A missing debugger
produces a notification, and a missing pytest module appears in task output.
