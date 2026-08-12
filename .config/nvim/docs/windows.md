# Native Windows (x86_64)

This document describes the current state of this config when running native
`nvim.exe` on 64-bit Windows 10 or 11. WSL is a Linux environment and should
follow the normal Linux setup instead.

Native Windows support is usable, but it is not yet equivalent to macOS/Linux.
Plugin installation, LSP/DAP management, search, the external file opener, and
workspace-session storage have Windows-capable implementations. The remaining
platform-specific gaps are listed below; in particular, terminal process
inspection currently depends on Unix-style `ps` and `pgrep` commands.

| Area | Current native Windows status |
|---|---|
| Core editing and `vim.pack` | Supported when Neovim and Git are on `PATH` |
| Mason LSP/DAP installation | Mostly supported; the config has one manual POSIX `PATH` assignment |
| Treesitter | Supported with `tree-sitter`, `curl`, `tar`, and a C compiler |
| Search and file picker | Supported with native `rg.exe` and `fd.exe` |
| External file/URL opener | Supported through Windows `rundll32` |
| Workspace session JSON | Supported; snapshots remain local to each canonical Windows root |
| Terminal close/session guard | Fail-closed unless compatible `ps` and `pgrep` are available |
| Git worktrees | Mostly supported; one Diffview merge-base helper is POSIX-only |
| Kulala | Supported on Windows x86_64 only |
| Automated tests | No native PowerShell runner; current suite is POSIX-oriented |

## Config location

Neovim normally reads the config from `%LOCALAPPDATA%\nvim`. Confirm the actual
path on the machine from inside Neovim:

```vim
:lua print(vim.fn.stdpath("config"))
```

Either place this checkout at that path or create a directory junction from the
Neovim config path to an existing checkout. In PowerShell, with the target path
changed to match the local clone:

```powershell
$configPath = Join-Path $env:LOCALAPPDATA 'nvim'
New-Item -ItemType Junction -Path $configPath -Target 'C:\src\dotfiles\.config\nvim'
```

`New-Item` expects `$configPath` not to exist already. Back up or move an
existing config deliberately before creating the junction.

## Required software

Make the following commands available on `PATH` before starting Neovim:

- Neovim 0.12 or newer (`nvim.exe`).
- Git 2.31 or newer. It is used by `vim.pack`, Gitsigns, Diffview, and the
  worktree workflow.
- PowerShell (`pwsh.exe` or `powershell.exe`), `curl.exe`, and `tar.exe`.
- An archive extractor supported by Mason, such as 7-Zip.
- `tree-sitter` CLI 0.26.1 or newer and a C compiler (MSVC, clang, or gcc) for
  nvim-treesitter parser installation.

These are strongly recommended:

- ripgrep (`rg.exe`) for grep and live grep.
- fd (`fd.exe`) for file discovery.
- A Nerd Font configured in the terminal for icons.
- Node.js and npm for the TypeScript/JavaScript language server, debug adapter,
  and npm-based formatters.

Optional feature-specific commands are described in
[dependencies.md](dependencies.md). Database workflows additionally need the
matching `psql.exe`, `mysql.exe`, or `sqlite3.exe`. Formatters are intentionally
resolved from the project or system `PATH`, not installed automatically by this
config.

Kulala's downloaded backend supports Windows x86_64, but not Windows ARM64.
This guide therefore targets x86_64 Windows only.

You can check the core commands from PowerShell with:

```powershell
Get-Command nvim, git, curl, tar, tree-sitter
Get-Command rg, fd
```

## First start

Start Neovim from the project that should become the initial workspace:

```powershell
Set-Location C:\src\project
nvim
```

Review the workspace trust prompt before allowing project-local configuration
or project tooling. Then run these commands interactively:

```vim
:PackRevert
:PackLspInstall
:TSUpdate
:PackHealth
:checkhealth
```

`:PackRevert` aligns plugins with the committed lockfile. `:PackLspInstall`
without arguments installs all configured Mason LSP servers, DAP adapters, and
Treesitter parsers; language names may be passed to install a smaller set.

`codebook-lsp` is the exception: the config intentionally does not install it
through Mason. Put `codebook-lsp.exe` on `PATH` to enable spelling diagnostics,
or leave it absent and that feature will remain disabled.

For deeply nested repositories, Windows long-path support may also be needed.
Enable the operating-system policy first; the matching Git setting is:

```powershell
git config --global core.longpaths true
```

This is an optional user-wide Git change, not a command run by the config.

## Workspace sessions on Windows

Workspace sessions themselves do not use shell scripts. They are private,
atomic JSON snapshots stored below Neovim's state directory. Print the actual
state directory with:

```vim
:lua print(vim.fn.stdpath("state"))
```

The snapshots are under its `workspace-sessions` subdirectory. Each trusted,
canonical workspace root has an independent snapshot containing relative file
paths, split layout, window views, active window, tab-local working directory,
and Bufferline pins. File contents and executable Vim commands are not stored.

Use these commands as on macOS/Linux:

```vim
:WorkspaceSessionSave
:WorkspaceSessionRestore
```

Session validation rejects path traversal, paths outside the trusted root, and
symlink/junction escapes. A snapshot is bound to its canonical workspace root,
so it should be treated as machine-local state rather than copied between a
Linux/macOS checkout and a Windows checkout. Windows protects the state files
through the user profile's ACLs; Unix `0600` permission semantics do not apply
in the same way.

### Terminal close and restore guard

The close/session guard intentionally fails closed. Before closing a workspace
tab or replacing its layout during session restore, it checks for modified
buffers, active terminal child processes, and running Overseer tasks.

Terminal process inspection currently calls `ps` and `pgrep`. A normal native
Windows installation does not provide compatible versions, so an open terminal
whose state cannot be inspected blocks ordinary close and session restore. This
is deliberate: an unavailable inspection tool is not treated as an idle
terminal.

On native Windows, use one of these approaches:

- Exit and close the workspace terminal before `:q` or
  `:WorkspaceSessionRestore`.
- Install compatible `ps.exe` and `pgrep.exe` adapters and verify their process
  output matches the expectations in `lua/core/workspace_tab_close.lua`.
- Use `:q!` or `:qa!` only when intentionally bypassing the close guard. There
  is no bang override for `:WorkspaceSessionRestore`; close the terminal first.

The workspace terminal also currently prefers any `zsh` found on `PATH`. Git
for Windows or MSYS may expose a `zsh.exe`, causing the floating terminal to use
that shell instead of PowerShell. If native PowerShell behavior is required,
keep that Unix `zsh` out of Neovim's `PATH` until the terminal resolver gains an
explicit Windows shell policy.

## Current Windows-specific gaps

The following items still need code changes before native Windows can be called
fully supported:

- `lua/plugins/lsp/init.lua` manually prepends Mason's `bin` directory with the
  POSIX `:` separator. Mason later applies its own platform-aware `PATH`
  handling, but the earlier assignment can damage the first entry in a Windows
  `PATH` and should be replaced with `vim.fs.joinpath` plus the platform path
  separator.
- The Diffview merge-base helper in `lua/core/git/feature.lua` builds a POSIX
  shell pipeline using `/dev/null`, `cat`, `sort`, `uniq`, `tail`, and `cut`.
  Diffview's general Git UI can work, but that particular calculation is not
  native-Windows compatible.
- Terminal child-process detection has no PowerShell/CIM or Windows API adapter;
  the fail-closed behavior described above applies.
- `tests/run.sh` and several fixtures assume a POSIX shell and Unix process/file
  semantics. There is currently no native PowerShell test runner, so passing the
  suite from WSL verifies the Linux path, not `nvim.exe` behavior.
- Project-owned Overseer commands and `.vscode/tasks.json` entries may themselves
  contain `sh`, forward-slash executable paths, or other Unix-specific commands.
  Give those tasks Windows-specific commands when required.
- Windows reserved file names, trailing dots/spaces, UNC database paths, and
  cross-volume junction edge cases do not have dedicated regression coverage.

For SQLite profiles, prefer forward slashes and the current URI form
`sqlite://C:/path/to/app.db`. PostgreSQL and MySQL URLs are not affected by drive
letters. See [database.md](database.md) for profile and credential handling.

## Verification checklist

After provisioning, verify at least the following in native `nvim.exe`:

1. `:checkhealth` reports Git, Mason, Treesitter, clipboard, and provider status.
2. `:PackHealth` reports the lockfile-managed plugin set correctly.
3. A file picker and live grep can find project files (`fd.exe` and `rg.exe`).
4. A configured LSP attaches and formatting resolves the expected executable.
5. `:WorkspaceSessionSave`, a normal restart, and
   `:WorkspaceSessionRestore` preserve the workspace layout.
6. An open terminal blocks normal workspace close when it cannot be inspected,
   and closing that terminal allows the close.
7. `:GitWorktrees` can list worktrees and `:restart` can reopen a selected one.
8. Kulala and database commands are tested only if their optional dependencies
   are installed.

A minimal startup smoke test from PowerShell is:

```powershell
nvim --headless -n -i NONE "+lua print('startup-ok')" +qa
```

The broader repository verification procedure remains documented in
[verification.md](verification.md), with the POSIX test-suite limitation above.
