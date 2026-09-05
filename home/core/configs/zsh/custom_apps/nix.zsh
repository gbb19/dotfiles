# Nix & NixOS shortcuts.
# The helper gives both an interactive menu (`nix-menu`) and scriptable
# subcommands (`nix-menu check`, `nix-menu switch hyperv`, etc.).

export DOTFILES_DIR="${DOTFILES_DIR:-$HOME/Repos/github.com/gbb19/dotfiles}"
NIX_HELPER="${${(%):-%x}:A:h}/nix.sh"

if [[ -x "$NIX_HELPER" ]]; then
  nix-menu() {
    "$NIX_HELPER" "$@"
  }
fi

if command -v nix >/dev/null 2>&1; then
  alias nchk='nix-menu check'
  alias nup='nix-menu update'
  alias ngc='nix-menu gc --yes'
  alias nopt='nix-menu optimise'
fi

if command -v nixos-rebuild >/dev/null 2>&1; then
  alias nsw='nix-menu switch'
fi
