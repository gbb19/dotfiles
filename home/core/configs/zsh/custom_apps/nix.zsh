# Nix & NixOS Shortcuts
# These aliases will only be enabled when Nix is present on the system

if command -v nix >/dev/null 2>&1; then
  alias nchk='nix flake check ~/dotfiles'
  alias nup='nix flake update --flake ~/dotfiles'
  alias ngc='sudo nix-collect-garbage -d && nix-collect-garbage -d'
  alias nopt='sudo nix-store --optimise'
fi

if command -v nixos-rebuild >/dev/null 2>&1; then
  alias nsw='sudo nixos-rebuild switch --flake ~/dotfiles#hyperv'
fi
